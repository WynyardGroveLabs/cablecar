import AppKit
import CoreServices
import IOKit
import IOKit.usb
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

struct Device: Decodable, Identifiable, Equatable {
    var name, udid, model: String
    var version, build, transport: String?
    var connected: Bool
    var slow_cable: Bool
    var state: String  // ready, copying, unpacking, stalled, missing
    var bytes: Double
    var total: Double?
    var auto_ok: Bool

    var id: String { udid }
    var isUSB: Bool { transport == "wired" }
    var isCopying: Bool { state == "copying" || state == "unpacking" }
    var isReachable: Bool { isUSB || connected }
    var key: String { udid + (build ?? "") }
    var fraction: Double? { total.map { min(bytes / $0, 0.99) } }
}

struct SchemeList: Decodable {
    var schemes: [String]
    var `default`: String
}

struct Failure: Error { var text: String }

enum RunPhase: Int, CaseIterable {
    case building, installing, opening
    var label: String { ["Build", "Install", "Open"][rawValue] }
}

struct RunResult {
    var ok: Bool
    var title, text: String
    var log: String?

    static func failure(_ raw: String, scheme: String) -> RunResult {
        var log: String?
        var lines: [String] = []
        for line in raw.split(separator: "\n").map(String.init) {
            if line.hasPrefix("Full log: ") { log = String(line.dropFirst(10)); continue }
            // "/long/path/File.swift:12:5: error: message" reads better as "File.swift:12: message"
            if let match = line.firstMatch(of: #/^/.*/([^/:]+:\d+)(?::\d+)?: (?:fatal )?error: (.*)$/#) {
                lines.append("\(match.1): \(match.2)")
            } else {
                lines.append(line.replacing("cablecar: ", with: "").replacing("xcodebuild: error: ", with: ""))
            }
        }
        let title = switch lines.first {
        case "build failed": "\(scheme) didn't build"
        case "install failed": "\(scheme) didn't install"
        case let line? where line.hasPrefix("launch failed"): "\(scheme) didn't open"
        default: "Couldn't run \(scheme)"
        }
        if lines.first == "build failed", lines.count > 1 { lines.removeFirst() }
        return RunResult(ok: false, title: title, text: lines.joined(separator: "\n"), log: log)
    }
}

/// Runs the bundled cablecar script and streams its output.
final class Tool: @unchecked Sendable {
    private let process = Process()

    func run(_ arguments: [String], onLine: (@Sendable (String) -> Void)? = nil) async throws -> String {
        let script = Bundle.main.path(forResource: "cablecar", ofType: nil) ?? ""
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-u", script] + arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        async let errors = Tool.drain(err, onLine: nil)
        let output = await Tool.drain(out, onLine: onLine)
        let problem = await errors
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw Failure(text: problem.isEmpty ? output : problem)
        }
        return output
    }

    func cancel() {
        if process.isRunning { process.interrupt() }
    }

    private static func drain(_ pipe: Pipe, onLine: (@Sendable (String) -> Void)?) async -> String {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                var all = Data(), line = Data()
                while case let chunk = pipe.fileHandleForReading.availableData, !chunk.isEmpty {
                    all.append(chunk)
                    guard let onLine else { continue }
                    line.append(chunk)
                    while let end = line.firstIndex(of: 10) {
                        onLine(String(decoding: line[line.startIndex..<end], as: UTF8.self))
                        line = Data(line[line.index(after: end)...])
                    }
                }
                done.resume(returning: String(decoding: all, as: UTF8.self))
            }
        }
    }
}

/// Calls back when anything under a folder changes, a moment after the last change.
final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let changed: @MainActor () -> Void

    init(_ path: String, changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let watch = Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watch.changed() }
        }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

/// Calls back when a USB device is plugged in or removed. Lives as long as the app.
@MainActor
final class USBWatch {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private let changed: @MainActor () -> Void

    init(changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        IONotificationPortSetDispatchQueue(port, .main)
        let callback: IOServiceMatchingCallback = { info, iterator in
            USBWatch.drain(iterator)
            guard let info else { return }
            let watch = Unmanaged<USBWatch>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watch.changed() }
        }
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            IOServiceAddMatchingNotification(port, event, IOServiceMatching("IOUSBHostDevice"), callback,
                                             Unmanaged.passUnretained(self).toOpaque(), &iterator)
            USBWatch.drain(iterator)  // the notification is armed once existing devices are read
        }
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }
}

@MainActor @Observable
final class Model {
    var devices: [Device] = []
    var loaded = false
    var statusError: String?
    var rates: [String: Double] = [:]

    var projects: [String] { didSet { defaults.set(projects, forKey: "projects") } }
    var project: String { didSet { defaults.set(project, forKey: "project"); loadSchemes(); watchProject() } }
    var schemes: [String] = []
    var scheme = "" {
        didSet {
            guard !scheme.isEmpty else { return }
            defaults.set(scheme, forKey: "scheme:" + project)
            buildAhead()
        }
    }
    var target = ""
    var autoCopy: Bool { didSet { defaults.set(autoCopy, forKey: "autoCopy") } }
    var autoBuild: Bool {
        didSet {
            defaults.set(autoBuild, forKey: "autoBuild")
            watchProject()
            if autoBuild { buildAhead() } else { aheadTool?.cancel() }
        }
    }
    /// The project and scheme whose latest changes are built and waiting, if any.
    var builtAhead: String?

    var runPhase = RunPhase.building
    var result: RunResult?
    var runTool: Tool?
    var copyTool: Tool?
    var aheadTool: Tool?
    var copyError: String?

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var samples: [String: [(Date, Double)]] = [:]
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored private var projectWatch: FolderWatch?
    @ObservationIgnored private var usbWatch: USBWatch?
    @ObservationIgnored private var changedAgain = false

    init() {
        projects = defaults.stringArray(forKey: "projects") ?? []
        project = defaults.string(forKey: "project") ?? ""
        autoCopy = defaults.bool(forKey: "autoCopy")
        autoBuild = defaults.bool(forKey: "autoBuild")
        loadSchemes()
        watchProject()
        usbWatch = USBWatch { [weak self] in
            // The phone takes a moment after plugging in before it answers.
            for delay in [0.3, 1.5, 4] {
                Task { try? await Task.sleep(for: .seconds(delay)); await self?.refresh() }
            }
        }
        Task {
            while true {
                await refresh()
                let busy = devices.contains(where: \.isCopying)
                try? await Task.sleep(for: .seconds(busy ? 5 : 15))
            }
        }
    }

    var copying: Device? { devices.first(where: \.isCopying) }
    var reachable: [Device] { devices.filter(\.isReachable) }
    var runDevice: Device? {
        reachable.first { $0.udid == target } ?? reachable.first(where: \.isUSB) ?? reachable.first
    }
    var canRun: Bool { runTool == nil && !scheme.isEmpty && runDevice != nil }

    func refresh() async {
        do {
            let text = try await Tool().run(["status", "--json"])
            let fresh = try JSONDecoder().decode([Device].self, from: Data(text.utf8))
            devices = fresh.sorted { ($0.isReachable ? 0 : 1, $0.name) < ($1.isReachable ? 0 : 1, $1.name) }
            statusError = nil
        } catch {
            statusError = (error as? Failure)?.text ?? error.localizedDescription
        }
        loaded = true
        for device in devices { measure(device) }
        attempted.formIntersection(devices.filter(\.isUSB).map(\.key))
        if autoCopy, copyTool == nil,
           let next = devices.first(where: { $0.auto_ok && !attempted.contains($0.key) }) {
            copy(next)
        }
    }

    private func measure(_ device: Device) {
        guard device.state == "copying" else {
            samples[device.key] = nil
            rates[device.key] = nil
            return
        }
        let list = Array(((samples[device.key] ?? []) + [(Date(), device.bytes)]).suffix(12))
        samples[device.key] = list
        let span = list.last!.0.timeIntervalSince(list.first!.0)
        rates[device.key] = span > 0 ? max(0, list.last!.1 - list.first!.1) / span : nil
    }

    func copy(_ device: Device) {
        guard copyTool == nil else { return }
        attempted.insert(device.key)
        copyError = nil
        let tool = Tool()
        copyTool = tool
        Task {
            do {
                _ = try await tool.run(["prep", "--wifi", "--device", device.udid])
            } catch {
                let text = (error as? Failure)?.text ?? error.localizedDescription
                copyError = text.split(separator: "\n").last.map(String.init)
            }
            copyTool = nil
            await refresh()
        }
    }

    func addProject() {
        let panel = NSOpenPanel()
        panel.message = "Choose an Xcode project, workspace, or the folder that holds one"
        panel.canChooseDirectories = true
        panel.allowedContentTypes = ["com.apple.xcode.project", "com.apple.dt.document.workspace"]
            .compactMap { UTType($0) } + [.folder]
        NSApp.activate()
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        if !projects.contains(path) { projects.append(path) }
        project = path
    }

    func removeProject() {
        projects.removeAll { $0 == project }
        project = projects.first ?? ""
    }

    func loadSchemes() {
        schemes = []
        scheme = ""
        result = nil
        let path = project
        guard !path.isEmpty else { return }
        Task {
            do {
                let text = try await Tool().run(["schemes", path])
                let list = try JSONDecoder().decode(SchemeList.self, from: Data(text.utf8))
                guard path == project else { return }
                schemes = list.schemes
                let saved = defaults.string(forKey: "scheme:" + path) ?? list.default
                scheme = schemes.contains(saved) ? saved : schemes.first ?? ""
            } catch {
                guard path == project else { return }
                result = .failure((error as? Failure)?.text ?? error.localizedDescription, scheme: "this project")
            }
        }
    }

    // MARK: Building ahead

    var aheadKey: String { project + "\n" + scheme }

    private func watchProject() {
        projectWatch = nil
        guard autoBuild, !project.isEmpty else { return }
        let url = URL(fileURLWithPath: project)
        let folder = ["xcodeproj", "xcworkspace"].contains(url.pathExtension) ? url.deletingLastPathComponent() : url
        projectWatch = FolderWatch(folder.path) { [weak self] in self?.buildAhead() }
    }

    /// Builds in the background so the next Run only has to install. If the code doesn't compile yet,
    /// that's normal while typing, so errors wait until someone presses Run.
    func buildAhead() {
        guard autoBuild, !scheme.isEmpty, runTool == nil, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        guard aheadTool == nil else { changedAgain = true; return }
        let tool = Tool(), key = aheadKey
        aheadTool = tool
        changedAgain = false
        Task {
            let output = try? await tool.run(["run", project, "--scheme", scheme, "--background"])
            aheadTool = nil
            builtAhead = output == nil ? nil : key
            if changedAgain || key != aheadKey { buildAhead() }
        }
    }

    func run() {
        guard canRun, let device = runDevice else { return }
        let tool = Tool()
        runTool = tool
        runPhase = .building
        result = nil
        let name = scheme, start = Date()
        Task {
            do {
                _ = try await tool.run(["run", project, "--scheme", name, "--device", device.udid]) { line in
                    Task { @MainActor in
                        guard self.runTool === tool else { return }
                        if line.hasPrefix("Installing") { self.runPhase = .installing }
                        if line.hasPrefix("Launching") { self.runPhase = .opening }
                    }
                }
                runTool = nil
                let seconds = Date().timeIntervalSince(start)
                let time = seconds < 10 ? String(format: "%.1f", seconds) : "\(Int(seconds))"
                result = RunResult(ok: true, title: "\(name) is running", text: "On \(device.name), after \(time)s")
                buildAhead()
                try? await Task.sleep(for: .seconds(60))
                if runTool == nil, result?.ok == true { result = nil }
            } catch {
                runTool = nil
                let text = (error as? Failure)?.text ?? error.localizedDescription
                result = text.contains("Stopped.") ? nil : .failure(text, scheme: name)
            }
        }
    }

    func stopAll() {
        runTool?.cancel()
        copyTool?.cancel()
        aheadTool?.cancel()
    }
}

// MARK: - App

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    static let model = Model()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Developer aids: `--snapshot out.png` draws the panel and quits (add `--dark`, or `--run` to
        // press Run first); `--icon out.png` draws the app icon.
        let arguments = CommandLine.arguments
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if let path = value("--icon") {
            draw(IconArt(), to: path, dark: false)
            NSApp.terminate(nil)
        }
        guard let path = value("--snapshot") else { return }
        Task {
            while !Self.model.loaded { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(6))
            if arguments.contains("--run") {
                Self.model.run()
                try? await Task.sleep(for: .seconds(2))
            }
            draw(Panel(model: Self.model).background(Color(nsColor: .windowBackgroundColor)), to: path,
                 dark: arguments.contains("--dark"))
            NSApp.terminate(nil)
        }
    }

    private func draw(_ content: some View, to path: String, dark: Bool) {
        let view = NSHostingView(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func applicationWillTerminate(_ notification: Notification) { Self.model.stopAll() }
}

/// The menu bar ignores SwiftUI opacity, so dimming has to be drawn into the image.
private func menuIcon(_ name: String, dimmed: Bool) -> NSImage {
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))!
    let image = NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: dimmed ? 0.4 : 1)
        return true
    }
    image.isTemplate = true
    return image
}

@main
struct CablecarApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            Panel(model: Delegate.model)
        } label: {
            let model = Delegate.model
            let busy = model.runTool != nil || model.copying != nil
            // Dimmed until there's a device to run on, over USB or Wi-Fi.
            let away = !busy && model.runDevice == nil
            Image(nsImage: menuIcon(busy ? "cablecar.fill" : "cablecar", dimmed: away))
                .accessibilityLabel(away ? "Cablecar, no device connected" : "Cablecar")
            if let fraction = model.copying?.fraction { Text("\(Int(fraction * 100))%") }
        }
        .menuBarExtraStyle(.window)
    }
}
