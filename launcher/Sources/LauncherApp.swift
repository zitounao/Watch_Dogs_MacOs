// SPDX-License-Identifier: GPL-2.0-or-later
// Watch_Dogs for macOS launcher: checks the Mac, finds the player's dump, builds and runs the game.

import AppKit
import SwiftUI

@main
struct LauncherApp: App {
    @StateObject private var model = Launcher()
    var body: some Scene {
        Window("Watch_Dogs Launcher", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 640, idealWidth: 700, minHeight: 640, idealHeight: 780)
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @EnvironmentObject var m: Launcher

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                requirementsSection
                gameSection
                displaySection
                foldersSection
            }
            .formStyle(.grouped)
            Divider()
            footer
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            m.refreshBuildState()
            if !m.building { m.checkRequirements() }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 14) {
            gameIcon
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Watch_Dogs for macOS").font(.title2.bold())
                Text("A static recompile of the PS4 version. You need your own decrypted dump.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
    }

    @ViewBuilder private var gameIcon: some View {
        if let img = NSImage(contentsOfFile: m.dumpPath + "/sce_sys/icon0.png") {
            Image(nsImage: img).resizable()
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                Image(systemName: "gamecontroller").font(.title).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: sections

    private var requirementsSection: some View {
        Section {
            if m.requirementsMet && !m.showRequirements {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("This Mac is ready")
                    Spacer()
                    Button("Details") { m.showRequirements = true }.buttonStyle(.link)
                }
            } else {
            ForEach(m.requirements) { r in
                HStack(alignment: .firstTextBaseline) {
                    stateIcon(r.state)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name)
                        Text(r.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let fix = r.fix, r.state != .ok {
                        Button("Copy install command") { m.copy(fix) }
                            .help("Paste it into Terminal: " + fix)
                    }
                }
            }
            }
        } header: {
            HStack {
                Text("Requirements")
                Spacer()
                Button("Check again") { m.checkRequirements() }.buttonStyle(.link).font(.caption)
            }
        }
    }

    private var gameSection: some View {
        Section("Game") {
            folderRow("Game dump", path: m.dumpPath, placeholder: "Choose the extracted CUSAxxxxx folder") {
                m.choose(folder: m.dumpPath, prompt: "Use this dump") { m.dumpPath = $0 }
            }
            if let err = m.dumpError {
                Label(err, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
            if let g = m.game {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(g.title)  ·  \(g.titleID)  ·  version \(g.version)")
                        Text(g.sha256.isEmpty ? "Checking eboot.bin…" : "eboot.bin \(g.sha256.prefix(16))…")
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !g.sha256.isEmpty {
                        badge(g.tested ? "Tested" : "Untested", color: g.tested ? .green : .orange)
                            .help(g.tested ? "Known to build and play. \(g.note)"
                                  : "This version has not been tested. It may not start or may have glitches.")
                    }
                }
                if !g.sha256.isEmpty && !g.tested {
                    Label("Only US CUSA00021 v01.00 has been tested. You can still try this version.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                }
            }
            HStack {
                if m.isBuilt {
                    Label("Built" + (m.builtFrom.isEmpty ? "" : " from " + m.builtFrom.split(separator: " ").prefix(2).joined(separator: " v")),
                          systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Not built yet", systemImage: "hammer").foregroundStyle(.secondary)
                }
                Spacer()
                if m.building {
                    Button("Cancel") { m.cancelBuild() }
                }
                Button(m.isBuilt ? "Rebuild" : "Build game") { m.build(); m.showLog = true }
                    .disabled(!m.canBuild)
                    .help(m.requirementsMet ? "Recompiles eboot.bin for this Mac (about 6 GB, 15–60 minutes)"
                                            : "Install the missing requirements first")
            }
            if m.buildOnExternalDrive { externalDriveWarning }
            if m.building || m.buildError != nil || !m.buildWarnings.isEmpty {
                buildStatus
            }
        }
    }

    private var buildStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            if m.building {
                ProgressView(value: Double(max(m.buildStep - 1, 0)), total: Double(Launcher.buildSteps)) {
                    Text("Step \(m.buildStep) of \(Launcher.buildSteps): \(m.buildStepName)")
                }
            }
            ForEach(m.buildWarnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
            if let e = m.buildError {
                Label(e, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
            DisclosureGroup("Build log", isExpanded: $m.showLog) {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(m.buildLog.isEmpty ? " " : m.buildLog)
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(height: 160)
                    .onChange(of: m.buildLog) { proxy.scrollTo("end", anchor: .bottom) }
                }
            }
        }
    }

    private var displaySection: some View {
        Section("Display and performance") {
            Picker("Display", selection: $m.displayMode) {
                ForEach(DisplayMode.allCases) { Text($0.label).tag($0) }
            }
            if m.displayMode == .fullscreen {
                Text("macOS may slow fullscreen games down with Game Mode. Borderless fullscreen avoids it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("Frame rate cap", selection: $m.fps60) {
                Text("60 fps").tag(true)
                Text("30 fps (the PS4's cap)").tag(false)
            }
            Picker("Graphics", selection: $m.metal4) {
                Text("Metal 4").tag(true)
                Text("Metal 3").tag(false)
            }
            .disabled(ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26)
            VStack(alignment: .leading) {
                HStack {
                    Text("Texture cache")
                    Spacer()
                    Text("\(Int(m.textureCacheMB)) MB").monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $m.textureCacheMB, in: 1024...4096, step: 256)
                Text("Lower it if the Mac runs out of memory after long drives; 1536 MB suits 16 GB Macs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("MetalFX upscaling", isOn: $m.metalFX)
            Toggle("Show FPS counter", isOn: $m.fpsCounter)
            Toggle("Controller vibration", isOn: $m.vibration)
        }
    }

    private var foldersSection: some View {
        Section("Folders") {
            folderRow("Build", path: m.buildPath, note: "Recompiler and game app (about 6 GB)") {
                m.choose(folder: m.buildPath, prompt: "Build here") { m.buildPath = $0 }
            }
            if m.buildOnExternalDrive { externalDriveWarning }
            folderRow("Shader cache", path: m.cachePath, note: "Compiled shaders; delete it to rebuild them") {
                m.choose(folder: m.cachePath, prompt: "Use this folder") { m.cachePath = $0 }
            }
            folderRow("Saves and settings", path: m.dataPath, note: "Save games and game settings") {
                m.choose(folder: m.dataPath, prompt: "Use this folder") { m.dataPath = $0 }
            }
            folderRow("Logs", path: m.logPath, note: "One log per play session") {
                m.choose(folder: m.logPath, prompt: "Use this folder") { m.logPath = $0 }
            }
        }
    }

    // MARK: footer

    private var footer: some View {
        HStack {
            if m.running {
                Label("Playing", systemImage: "play.circle.fill").foregroundStyle(.green)
            } else if let log = m.lastLogFile {
                Button("Open last log") { NSWorkspace.shared.open(log) }.buttonStyle(.link)
            }
            Spacer()
            if m.running {
                Button("Quit game") { m.stopGame() }
            }
            Button {
                m.play()
            } label: {
                Label("Play", systemImage: "play.fill").frame(minWidth: 80)
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
            .disabled(!m.canPlay)
        }
        .padding(14)
    }

    // MARK: pieces

    private var externalDriveWarning: some View {
        Label("The build folder is on an external drive. The game runs its code from there and stutters; "
              + "choose a folder on this Mac's internal drive. The game dump itself can stay on an external drive.",
              systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange).font(.callout)
    }

    private func folderRow(_ title: String, path: String, placeholder: String = "", note: String? = nil,
                           choose: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(path.isEmpty ? placeholder : (path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let note { Text(note).font(.caption2).foregroundStyle(.tertiary) }
            }
            Spacer()
            if !path.isEmpty {
                Button { m.reveal(path) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show in Finder")
            }
            Button("Choose…", action: choose)
        }
    }

    private func stateIcon(_ s: Requirement.State) -> some View {
        switch s {
        case .ok: return Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warn: return Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .missing: return Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.caption.bold())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
