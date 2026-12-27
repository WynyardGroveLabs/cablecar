import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

struct Device: Decodable, Identifiable, Equatable {
    var name, udid, model: String
    var version, build, transport: String?
    var connected: Bool
    var state: String  // ready, copying, stalled, missing
    var bytes: Double
    var total: Double?
    var auto_ok: Bool

    var id: String { udid }
    var isUSB: Bool { transport == "wired" }
    var isReachable: Bool { isUSB || connected }
    var key: String { udid + (build ?? "") }
    var fraction: Double? { total.map { min(bytes / $0, 0.99) } }
    var link: String { isUSB ? "USB" : connected ? "Wi-Fi" : "Not connected" }
}

struct SchemeList: Decodable {
    var schemes: [String]
    var `default`: String
}

struct Failure: Error { var text: String }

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

@MainActor @Observable
final class Model {
    var devices: [Device] = []
    var loaded = false
    var statusError: String?
    var rates: [String: Double] = [:]

    var projects: [String] { didSet { defaults.set(projects, forKey: "projects") } }
    var project: String { didSet { defaults.set(project, forKey: "project"); loadSchemes() } }
    var schemes: [String] = []
    var scheme = "" { didSet { if !scheme.isEmpty { defaults.set(scheme, forKey: "scheme:" + project) } } }
    var target = ""
    var autoCopy: Bool { didSet { defaults.set(autoCopy, forKey: "autoCopy") } }

    var runStatus = ""
    var runFailed = false
    var runTool: Tool?
    var copyTool: Tool?
    var copyError: String?

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var samples: [String: [(Date, Double)]] = [:]
    @ObservationIgnored private var attempted: Set<String> = []

    init() {
        projects = defaults.stringArray(forKey: "projects") ?? []
        project = defaults.string(forKey: "project") ?? ""
        autoCopy = defaults.bool(forKey: "autoCopy")
        loadSchemes()
        Task {
            while true {
                await refresh()
                let busy = devices.contains { $0.state == "copying" }
                try? await Task.sleep(for: .seconds(busy ? 5 : 15))
            }
        }
    }

    var copying: Device? { devices.first { $0.state == "copying" } }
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
                runFailed = false
                runStatus = ""
            } catch {
                guard path == project else { return }
                runFailed = true
                runStatus = (error as? Failure)?.text ?? error.localizedDescription
            }
        }
    }

    func run() {
        guard canRun, let device = runDevice else { return }
        let tool = Tool()
        runTool = tool
        runFailed = false
        runStatus = "Starting…"
        let name = scheme
        Task {
            do {
                _ = try await tool.run(["run", project, "--scheme", name, "--device", device.udid]) { line in
                    Task { @MainActor in
                        if self.runTool === tool, line.hasPrefix("Build") || line.hasPrefix("Install") {
                            self.runStatus = line
                        }
                    }
                }
                runTool = nil
                runStatus = "\(name) is running on \(device.name)"
            } catch {
                runTool = nil
                let text = (error as? Failure)?.text ?? error.localizedDescription
                runFailed = !text.contains("Stopped.")
                runStatus = runFailed ? text.trimmingCharacters(in: .whitespacesAndNewlines) : "Stopped"
            }
        }
    }

    func stopAll() {
        runTool?.cancel()
        copyTool?.cancel()
    }
}

// MARK: - Views

struct DeviceRow: View {
    var device: Device
    var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: device.model.hasPrefix("iPad") ? "ipad" : "iphone").frame(width: 18)
                Text(device.name).fontWeight(.medium)
                Spacer()
                Text("iOS \(device.version ?? "?") · \(device.link)").font(.caption).foregroundStyle(.secondary)
            }
            Group {
                switch device.state {
                case "ready":
                    Label("Symbols ready", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                case "copying":
                    ProgressView(value: device.fraction)
                    Text(progress).monospacedDigit().foregroundStyle(.secondary)
                    if !device.isUSB { Text("Plug in by USB to copy much faster.").foregroundStyle(.orange) }
                default:
                    HStack {
                        Text(stopped).foregroundStyle(.secondary)
                        Spacer()
                        if model.copyTool != nil {
                            ProgressView().controlSize(.small)
                        } else if device.isReachable {
                            Button(device.isUSB ? "Copy symbols" : "Copy over Wi-Fi") { model.copy(device) }
                                .controlSize(.small)
                        }
                    }
                }
            }
            .font(.caption)
            .padding(.leading, 26)
        }
    }

    private var stopped: String {
        if device.state == "missing" { return "Symbols not copied" }
        return "Copy paused at \(gigabytes(device.bytes)). Unlock the device."
    }

    private var progress: String {
        // Copies can pass the estimate, because temporary files count too.
        let goal = device.total.map { device.bytes < $0 ? " of about " + gigabytes($0) : ", finishing" }
        var parts = [gigabytes(device.bytes) + (goal ?? "")]
        if let rate = model.rates[device.key] {
            parts.append(String(format: "%.1f MB/s", rate / 1e6))
            if let total = device.total, rate > 0, total > device.bytes {
                parts.append("\(max(1, Int((total - device.bytes) / rate / 60))) min left")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func gigabytes(_ value: Double) -> String { String(format: "%.1f GB", value / 1e9) }
}

struct Panel: View {
    @Bindable var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = model.statusError {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(4)
            } else if !model.loaded {
                HStack { ProgressView().controlSize(.small); Text("Looking for devices…") }
            } else if model.devices.isEmpty {
                Text("No devices. Plug in an iPhone and unlock it.").foregroundStyle(.secondary)
            }
            ForEach(model.devices) { DeviceRow(device: $0, model: model) }
            if let error = model.copyError {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
            }
            Divider()
            runner
            Divider()
            HStack {
                Toggle("Copy symbols when plugged in", isOn: $model.autoCopy).toggleStyle(.checkbox)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .font(.caption)
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 350)
    }

    @ViewBuilder private var runner: some View {
        if model.projects.isEmpty {
            Button("Choose Project…") { model.addProject() }.frame(maxWidth: .infinity)
        } else {
            HStack {
                Picker("Project", selection: $model.project) {
                    ForEach(model.projects, id: \.self) { path in
                        Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent).tag(path)
                    }
                }
                Menu {
                    Button("Add Project…") { model.addProject() }
                    Button("Remove from List") { model.removeProject() }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Project options")
            }
            .disabled(model.runTool != nil)
            if model.schemes.count > 1 {
                Picker("Scheme", selection: $model.scheme) {
                    ForEach(model.schemes, id: \.self) { Text($0).tag($0) }
                }
                .disabled(model.runTool != nil)
            }
            if model.reachable.count > 1 {
                Picker("Device", selection: Binding(
                    get: { model.runDevice?.udid ?? "" }, set: { model.target = $0 })) {
                    ForEach(model.reachable) { Text($0.name).tag($0.udid) }
                }
                .disabled(model.runTool != nil)
            }
            if model.runTool != nil {
                Button { model.runTool?.cancel() } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            } else {
                Button { model.run() } label: {
                    Label("Run", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .controlSize(.large).buttonStyle(.borderedProminent).disabled(!model.canRun)
            }
            if !model.runStatus.isEmpty {
                Text(model.runStatus)
                    .font(.caption).foregroundStyle(model.runFailed ? .red : .secondary)
                    .lineLimit(8).textSelection(.enabled)
            }
        }
    }
}

// MARK: - App

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    static let model = Model()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Developer aid: `Cablecar --snapshot out.png` draws the panel to a file and quits.
        guard let flag = CommandLine.arguments.firstIndex(of: "--snapshot"),
              CommandLine.arguments.count > flag + 1 else { return }
        let path = CommandLine.arguments[flag + 1]
        Task {
            while !Self.model.loaded { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(6))
            let view = NSHostingView(rootView: Panel(model: Self.model).background(Color(nsColor: .windowBackgroundColor)))
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) { Self.model.stopAll() }
}

@main
struct CablecarApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            Panel(model: Delegate.model)
        } label: {
            let model = Delegate.model
            Image(systemName: model.runTool != nil ? "hammer.fill" : model.copying != nil ? "iphone.and.arrow.forward" : "iphone")
                .accessibilityLabel("Cablecar")
            if let fraction = model.copying?.fraction { Text("\(Int(fraction * 100))%") }
        }
        .menuBarExtraStyle(.window)
    }
}
