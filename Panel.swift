import AppKit
import SwiftUI

func gigabytes(_ value: Double) -> String { String(format: "%.1f GB", value / 1e9) }

struct GoButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 38)
            .padding(.horizontal, 12)
            .foregroundStyle(enabled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .background(enabled ? AnyShapeStyle(Palette.current(scheme).go) : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .brightness(configuration.isPressed ? -0.08 : hovering && enabled ? 0.05 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onHover { hovering = $0 }
    }
}

struct DeviceRow: View {
    var device: Device
    var model: Model
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var selected: Bool { model.runDevice == device }
    private var choosable: Bool { device.isReachable && model.runTool == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { model.target = device.udid } label: {
                HStack(spacing: 10) {
                    Image(systemName: device.model.hasPrefix("iPad") ? "ipad" : "iphone")
                        .font(.system(size: 20)).frame(width: 24)
                        .foregroundStyle(selected ? AnyShapeStyle(Palette.current(scheme).go) : AnyShapeStyle(.secondary))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    badge.font(.system(size: 11, weight: .medium))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(choosable)
            .focusable(choosable)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let tip {
                Text(tip).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 34)
            }
            if needsCopy, device.isReachable {
                if model.copyTool != nil {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Starting copy…").font(.system(size: 11)) }
                        .padding(.leading, 34)
                } else {
                    Button(device.isUSB ? "Copy Symbols" : "Copy over Wi-Fi Anyway") { model.copy(device) }
                        .controlSize(.small).padding(.leading, 34)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(selected ? AnyShapeStyle(Palette.current(scheme).go.opacity(0.14))
                             : AnyShapeStyle(Color.primary.opacity(hovering && choosable ? 0.06 : 0)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(device.isReachable ? 1 : 0.7)
        .onHover { hovering = $0 }
    }

    private var system: String { device.model.hasPrefix("iPad") ? "iPadOS" : "iOS" }

    private var needsCopy: Bool { device.state == "missing" || device.state == "stalled" }

    private var subtitle: String { "\(system) \(device.version ?? "?"), " + (device.isUSB ? "USB" : device.connected ? "Wi-Fi" : "not connected") }

    @ViewBuilder private var badge: some View {
        switch device.state {
        case "ready":
            Label("Symbols ready", systemImage: "checkmark.circle.fill").fontWeight(.semibold)
                .foregroundStyle(Palette.current(scheme).good)
        case "copying":
            Text(device.fraction.map { "\(Int($0 * 100))%" } ?? "Copying").monospacedDigit()
        case "unpacking":
            Text("Unpacking")
        case "stalled":
            Label("Paused", systemImage: "pause.circle.fill").foregroundStyle(.secondary)
        default:
            Text("No symbols yet").foregroundStyle(.secondary)
        }
    }

    private var tip: String? {
        guard device.isReachable else { return nil }
        if device.state == "copying" {
            if device.slow_cable { return "This cable runs at USB 2 speed. A USB 3 cable copies faster." }
            return device.isUSB ? nil : "You're on Wi-Fi. Plug in a cable to go much faster."
        }
        if device.state == "unpacking" { return nil }
        if device.state == "ready" {
            return "Nothing to copy until your next \(system) update. Then you can copy here, by USB or Wi\u{2011}Fi."
        }
        if device.slow_cable { return "Needed for debugging, not for Run. This cable runs at USB 2 speed; a USB 3 cable copies faster." }
        return device.isUSB ? "Needed for debugging, not for Run."
            : "Needed for debugging, not for Run. Plug in a cable for a much faster copy."
    }
}

struct Panel: View {
    @Bindable var model: Model

    var body: some View {
        VStack(spacing: 0) {
            CableScene(position: scene.position, moving: scene.moving, title: scene.title, detail: scene.detail)
            VStack(alignment: .leading, spacing: 14) {
                if let error = model.statusError {
                    Problem(title: "Couldn't check for devices", text: error, log: nil)
                }
                if !model.devices.isEmpty {
                    VStack(spacing: 2) { ForEach(model.devices) { DeviceRow(device: $0, model: model) } }
                        .padding(.horizontal, -4)
                }
                if let error = model.copyError { Problem(title: "Copy didn't finish", text: error, log: nil) }
                runner
                Divider()
                footer
            }
            .padding(16)
        }
        .frame(width: Cable.size.width)
    }

    // MARK: What the scene says

    private var scene: (position: Double, moving: Bool, title: String, detail: String) {
        if model.runTool != nil {
            let device = model.runDevice?.name ?? "your device"
            switch model.runPhase {
            case .building: return (1, true, "Building \(model.scheme)", "Next stop: \(device)")
            case .installing: return (0.5, true, "Installing \(model.scheme)", "On its way to \(device)")
            case .opening: return (0, true, "Opening \(model.scheme)", "Keep \(device) unlocked")
            }
        }
        if let device = model.copying, device.state == "unpacking" {
            return (1, true, "Unpacking symbols", "About a minute left")
        }
        if let device = model.copying {
            var detail = gigabytes(device.bytes)
            if let total = device.total {
                detail += device.bytes < total ? " of about \(gigabytes(total))" : ", finishing up"
                if let rate = model.rates[device.key], rate > 0, total > device.bytes {
                    detail += ", \(max(1, Int((total - device.bytes) / rate / 60))) min left"
                }
            }
            if let rate = model.rates[device.key] { detail += String(format: " (%.1f MB/s)", rate / 1e6) }
            return (device.fraction ?? 0.5, true, "Copying symbols", detail)
        }
        if let result = model.result, result.ok { return (0, false, result.title, result.text) }
        if model.statusError != nil { return (0, false, "Something's in the way", "Details below") }
        if !model.loaded { return (0, false, "Looking for devices…", "This takes a second") }
        guard let device = model.runDevice else {
            return (0, false, "Plug in your iPhone", "Unlock it, and tap Trust if it asks")
        }
        if let result = model.result { return (1, false, result.title, "Details below") }
        let title = model.projects.isEmpty ? "Pick a project to start" : "Ready to run"
        switch device.state {
        case _ where model.aheadTool != nil: return (1, false, title, "Building your latest changes ahead of time")
        case _ where model.autoBuild && model.builtAhead == model.aheadKey:
            return (1, false, title, "Your latest changes are already built")
        case "ready": return (1, false, title, "\(device.name) is set up for debugging too")
        case "stalled": return (device.fraction ?? 0.3, false, "Copy paused", "Unlock \(device.name) and keep it nearby")
        default: return (0, false, title, "\(device.name) hasn't copied its symbols yet")
        }
    }

    // MARK: Project and Run

    @ViewBuilder private var runner: some View {
        if model.projects.isEmpty {
            Button { model.addProject() } label: { Label("Choose Xcode Project…", systemImage: "folder") }
                .buttonStyle(GoButton())
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Picker("Project", selection: $model.project) {
                        ForEach(model.projects, id: \.self) { Text(name($0)).tag($0) }
                    }
                    .labelsHidden()
                    if model.schemes.count > 1 {
                        Picker("Scheme", selection: $model.scheme) {
                            ForEach(model.schemes, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .help("Scheme to build")
                    }
                    Spacer(minLength: 0)
                    Menu {
                        Button("Add Project…") { model.addProject() }
                        Button("Remove \(name(model.project)) from List") { model.removeProject() }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Project options")
                }
                .controlSize(.large)
                .disabled(model.runTool != nil)
                if model.runTool != nil {
                    Steps(phase: model.runPhase)
                    Button { model.runTool?.cancel() } label: {
                        Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .controlSize(.large).keyboardShortcut(".", modifiers: .command)
                } else {
                    Button { model.run() } label: {
                        Label(model.runDevice.map { "Run on \($0.name)" } ?? "Connect a device to run", systemImage: "play.fill")
                    }
                    .buttonStyle(GoButton()).disabled(!model.canRun)
                    .keyboardShortcut("r", modifiers: .command).help("Build, install and open (⌘R)")
                }
            }
        }
        if let result = model.result, !result.ok {
            Problem(title: "What went wrong", text: result.text, log: result.log)
        }
    }

    private func name(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private func option(_ text: String) -> some View { Text(text).frame(maxWidth: .infinity, alignment: .leading) }

    private var footer: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $model.autoBuild) { option("Build ahead when I save") }
                    .help("Builds in the background, so Run only has to install")
                Toggle(isOn: $model.autoCopy) { option("Copy symbols when I plug in") }
            }
            .fixedSize()
            .toggleStyle(.switch).controlSize(.mini)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.borderless).keyboardShortcut("q", modifiers: .command)
        }
        .font(.system(size: 12))
    }
}

struct Steps: View {
    var phase: RunPhase
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RunPhase.allCases, id: \.self) { step in
                HStack(spacing: 5) {
                    if step == phase {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: step.rawValue < phase.rawValue ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(step.rawValue < phase.rawValue ? AnyShapeStyle(Palette.current(scheme).go) : AnyShapeStyle(.tertiary))
                    }
                    Text(step.label).fontWeight(step == phase ? .semibold : .regular)
                        .foregroundStyle(step.rawValue <= phase.rawValue ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(phase.rawValue + 1) of 3: \(phase.label)")
    }
}

struct Problem: View {
    var title, text: String
    var log: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.red)
            Text(text).font(.system(size: 11)).lineLimit(8).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Copy Error") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                if let log { Button("Open Log") { NSWorkspace.shared.open(URL(fileURLWithPath: log)) } }
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
