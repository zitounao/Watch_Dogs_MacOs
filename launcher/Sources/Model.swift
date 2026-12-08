// SPDX-License-Identifier: GPL-2.0-or-later
// Launcher state: settings, requirement checks, the game dump, building and running the game.

import AppKit
import Foundation

enum DisplayMode: String, CaseIterable, Identifiable {
    case windowed, borderless, fullscreen
    var id: String { rawValue }
    var label: String {
        switch self {
        case .windowed: return "Windowed"
        case .borderless: return "Borderless fullscreen"
        case .fullscreen: return "macOS fullscreen"
        }
    }
}

struct Requirement: Identifiable {
    enum State { case ok, warn, missing }
    let id: String
    let name: String
    let detail: String
    let state: State
    var fix: String? = nil
}

struct GameInfo {
    var titleID = ""
    var version = ""
    var title = ""
    var sha256 = ""
    var tested = false
    var note = ""
}

@MainActor
final class Launcher: ObservableObject {
    // Folders
    @Published var dumpPath: String { didSet { save("dumpPath", dumpPath); inspectDump() } }
    @Published var buildPath: String { didSet { save("buildPath", buildPath); refreshBuildState() } }
    @Published var cachePath: String { didSet { save("cachePath", cachePath) } }
    @Published var dataPath: String { didSet { save("dataPath", dataPath); loadGameSettings() } }
    @Published var logPath: String { didSet { save("logPath", logPath) } }
    // Display and performance
    @Published var displayMode: DisplayMode { didSet { save("displayMode", displayMode.rawValue) } }
    @Published var windowSize: String { didSet { save("windowSize", windowSize) } }
    @Published var fps60: Bool { didSet { save("fps60", fps60) } }
    @Published var metal4: Bool { didSet { save("metal4", metal4) } }
    @Published var textureCacheMB: Double { didSet { save("textureCacheMB", textureCacheMB) } }
    // Stored in the game's own settings file (also editable in game with Cmd+,)
    @Published var metalFX = false { didSet { writeGameSetting("upscale", metalFX) } }
    @Published var fpsCounter = false { didSet { writeGameSetting("hud", fpsCounter) } }
    @Published var vibration = true { didSet { writeGameSetting("vibration", vibration) } }

    @Published var requirements: [Requirement] = []
    @Published var game: GameInfo? = nil
    @Published var dumpError: String? = nil
    @Published var isBuilt = false
    @Published var builtFrom = ""
    @Published var building = false
    @Published var buildStep = 0
    @Published var buildStepName = ""
    @Published var buildLog = ""
    @Published var buildWarnings: [String] = []
    @Published var buildError: String? = nil
    @Published var running = false
    @Published var lastLogFile: URL? = nil
    @Published var showLog = false
    @Published var showRequirements = false

    private var buildProcess: Process?
    private var gameProcess: Process?
    private var loadingSettings = false
    private let defaults = UserDefaults.standard
    static let buildSteps = 6

    nonisolated static let resources = Bundle.main.resourceURL!.appendingPathComponent("repo")
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    init() {
        let d = UserDefaults.standard
        let support = Launcher.home + "/Library/Application Support/WatchDogsMac"
        dumpPath = d.string(forKey: "dumpPath") ?? ""
        buildPath = d.string(forKey: "buildPath") ?? support + "/build"
        cachePath = d.string(forKey: "cachePath") ?? Launcher.home + "/Library/Caches/PS4Recomp"
        dataPath = d.string(forKey: "dataPath") ?? Launcher.home + "/Library/Application Support/PS4Recomp"
        logPath = d.string(forKey: "logPath") ?? support + "/logs"
        displayMode = DisplayMode(rawValue: d.string(forKey: "displayMode") ?? "") ?? .windowed
        windowSize = d.string(forKey: "windowSize") ?? "1280x720"
        fps60 = d.object(forKey: "fps60") as? Bool ?? true
        metal4 = d.object(forKey: "metal4") as? Bool ?? true
        textureCacheMB = d.object(forKey: "textureCacheMB") as? Double ?? 1536
        checkRequirements()
        inspectDump()
        refreshBuildState()
        loadGameSettings()
    }

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    var appURL: URL { URL(fileURLWithPath: buildPath).appendingPathComponent("game/eboot.app") }
    var requirementsMet: Bool { !requirements.contains { $0.state == .missing } }
    var canBuild: Bool { requirementsMet && game != nil && !building && !running }
    var canPlay: Bool { isBuilt && !building && !running && FileManager.default.fileExists(atPath: dumpPath + "/eboot.bin") }

    // MARK: requirements

    func checkRequirements() {
        var r: [Requirement] = []
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        r.append(Requirement(id: "cpu", name: "Apple Silicon", detail: machine == "arm64" ? chipName() : "Intel Macs are not supported",
                             state: machine == "arm64" ? .ok : .missing))
        let os = ProcessInfo.processInfo.operatingSystemVersion
        r.append(Requirement(id: "os", name: "macOS 15 or newer", detail: "macOS \(os.majorVersion).\(os.minorVersion)" +
                             (os.majorVersion >= 26 ? "" : " (Metal 4 needs macOS 26; Metal 3 is used)"),
                             state: os.majorVersion >= 26 ? .ok : os.majorVersion >= 15 ? .warn : .missing))
        let gb = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
        r.append(Requirement(id: "mem", name: "16 GB memory", detail: "\(gb) GB", state: gb >= 16 ? .ok : .warn))
        let clt = run("/usr/bin/xcode-select", ["-p"]).status == 0
        r.append(Requirement(id: "clt", name: "Xcode Command Line Tools", detail: clt ? "Installed" : "Not installed",
                             state: clt ? .ok : .missing, fix: "xcode-select --install"))
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        r.append(Requirement(id: "brew", name: "Homebrew", detail: brew != nil ? "Installed" : "Not installed",
                             state: brew != nil ? .ok : .missing,
                             fix: "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""))
        if let brew {
            let bin = (brew as NSString).deletingLastPathComponent
            var missing: [String] = []
            for tool in ["git", "go", "cmake", "ninja"] where !FileManager.default.isExecutableFile(atPath: bin + "/" + tool) &&
                !FileManager.default.isExecutableFile(atPath: "/usr/bin/" + tool) {
                missing.append(tool)
            }
            for formula in ["freetype", "ffmpeg"] where run(brew, ["list", "--versions", formula]).status != 0 {
                missing.append(formula)
            }
            r.append(Requirement(id: "pkgs", name: "Build tools (git, go, cmake, ninja, freetype, ffmpeg)",
                                 detail: missing.isEmpty ? "Installed" : "Missing: " + missing.joined(separator: ", "),
                                 state: missing.isEmpty ? .ok : .missing,
                                 fix: missing.isEmpty ? nil : "brew install " + missing.joined(separator: " ")))
        }
        requirements = r
    }

    private func chipName() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    // MARK: the dump

    func inspectDump() {
        game = nil
        dumpError = nil
        guard !dumpPath.isEmpty else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: dumpPath + "/eboot.bin") else {
            dumpError = "No eboot.bin here. Choose the extracted game folder (CUSAxxxxx)."
            return
        }
        guard let sfo = try? Data(contentsOf: URL(fileURLWithPath: dumpPath + "/sce_sys/param.sfo")),
              let values = Launcher.parseSFO(sfo) else {
            dumpError = "sce_sys/param.sfo is missing or unreadable."
            return
        }
        let g = GameInfo(titleID: values["TITLE_ID"] ?? "?", version: values["APP_VER"] ?? "?", title: values["TITLE"] ?? "?")
        let norm = g.title.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard norm == "WATCHDOGS" else {
            dumpError = "This is \"\(g.title)\" (\(g.titleID)), not Watch_Dogs."
            return
        }
        game = g
        let path = dumpPath
        Task.detached {
            let sha = Launcher.sha256(path: path + "/eboot.bin")
            let table = (try? String(contentsOf: Launcher.resources.appendingPathComponent("versions.txt"), encoding: .utf8)) ?? ""
            let row = table.split(separator: "\n").first { $0.hasPrefix(sha) }
            await MainActor.run {
                guard self.dumpPath == path, var g = self.game else { return }
                g.sha256 = sha
                g.tested = row?.split(separator: " ").dropFirst().first == "tested"
                g.note = row.map { $0.split(separator: " ").dropFirst(4).joined(separator: " ") } ?? ""
                self.game = g
            }
        }
    }

    nonisolated static func parseSFO(_ d: Data) -> [String: String]? {
        guard d.count >= 20, d.prefix(4) == Data([0, 0x50, 0x53, 0x46]) else { return nil }
        func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 }
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        let keyOff = u32(8), valOff = u32(12), count = u32(16)
        var out: [String: String] = [:]
        for i in 0..<count {
            let e = 20 + 16 * i
            guard e + 16 <= d.count else { break }
            let kStart = keyOff + u16(e), fmt = u16(e + 2), len = u32(e + 4), vStart = valOff + u32(e + 12)
            guard let kEnd = d[kStart...].firstIndex(of: 0), vStart + len <= d.count else { continue }
            let key = String(decoding: d[kStart..<kEnd], as: UTF8.self)
            let raw = d[vStart..<vStart + len]
            out[key] = fmt == 0x0404 ? String(raw.count >= 4 ? u32(vStart) : 0)
                                     : String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return out
    }

    nonisolated static func sha256(path: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        p.arguments = ["-a", "256", path]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: out, as: UTF8.self).split(separator: " ").first.map(String.init) ?? ""
    }

    // MARK: building

    func refreshBuildState() {
        isBuilt = FileManager.default.fileExists(atPath: appURL.path + "/Contents/MacOS/eboot")
        builtFrom = (try? String(contentsOfFile: buildPath + "/game/.built-from", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func build() {
        guard canBuild else { return }
        building = true
        buildStep = 0
        buildStepName = "Starting"
        buildLog = ""
        buildWarnings = []
        buildError = nil
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Launcher.resources.appendingPathComponent("scripts/build.sh").path, "--dump", dumpPath, "--out", buildPath]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            guard !text.isEmpty else { return }
            Task { @MainActor in self?.consumeBuildOutput(text) }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                guard let self else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
                self.building = false
                self.buildProcess = nil
                if proc.terminationStatus != 0 && self.buildError == nil {
                    self.buildError = proc.terminationReason == .uncaughtSignal ? "Build cancelled."
                        : "The build failed (exit code \(proc.terminationStatus)). See the log below."
                }
                self.refreshBuildState()
            }
        }
        do {
            try p.run()
            buildProcess = p
        } catch {
            building = false
            buildError = "Could not start the build: \(error.localizedDescription)"
        }
    }

    func cancelBuild() { buildProcess?.terminate() }

    private func consumeBuildOutput(_ text: String) {
        buildLog += text
        if buildLog.count > 200_000 { buildLog = String(buildLog.suffix(150_000)) }
        for line in text.split(separator: "\n") where line.hasPrefix("@@") {
            let parts = line.dropFirst(2).split(separator: " ", maxSplits: 1).map(String.init)
            let rest = parts.count > 1 ? parts[1] : ""
            switch parts.first {
            case "step":
                let s = rest.split(separator: " ", maxSplits: 1)
                buildStep = Int(s.first ?? "0") ?? 0
                buildStepName = s.count > 1 ? String(s[1]) : ""
            case "warn": buildWarnings.append(rest)
            case "error": buildError = rest
            default: break
            }
        }
    }

    // MARK: game settings file (shared with the in-game Cmd+, window)

    private var settingsFile: String {
        dataPath + "/settings/" + (game?.titleID.isEmpty == false ? game!.titleID : "CUSA00021") + ".cfg"
    }

    func loadGameSettings() {
        loadingSettings = true
        defer { loadingSettings = false }
        let text = (try? String(contentsOfFile: settingsFile, encoding: .utf8)) ?? ""
        var v: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let kv = line.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { v[String(kv[0])] = String(kv[1]) }
        }
        metalFX = v["upscale"] == "1"
        fpsCounter = v["hud"] == "1"
        vibration = v["vibration"] != "0"
    }

    private func writeGameSetting(_ key: String, _ on: Bool) {
        guard !loadingSettings else { return }
        let path = settingsFile
        var lines = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init).filter { !$0.hasPrefix(key + "=") }
        lines.append("\(key)=\(on ? 1 : 0)")
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    // MARK: playing

    func play() {
        guard canPlay else { return }
        let fm = FileManager.default
        try? fm.createDirectory(atPath: logPath, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: cachePath, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: dataPath, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                formatOptions: [.withFullDate, .withTime, .withDashSeparatorInDate])
        let log = URL(fileURLWithPath: logPath).appendingPathComponent("game_\(stamp).log")
        fm.createFile(atPath: log.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: log) else { return }

        var env = ProcessInfo.processInfo.environment
        env["PS4_APP_DIR"] = dumpPath
        env["PS4RECOMP_CACHE_DIR"] = cachePath
        env["PS4RECOMP_DATA_DIR"] = dataPath
        env["PS4_GNM_METAL"] = metal4 ? "4" : "3"
        env["PS4_FLIP_RATE"] = fps60 ? "0" : "1"
        env["PS4_GNM_TEX_CACHE_MB"] = String(Int(textureCacheMB))
        switch displayMode {
        case .windowed: env["PS4_WINDOW_SIZE"] = windowSize
        case .borderless: env["PS4_BORDERLESS"] = "1"
        case .fullscreen: env["PS4_FULLSCREEN"] = "1"
        }
        let p = Process()
        p.executableURL = appURL.appendingPathComponent("Contents/MacOS/eboot")
        p.environment = env
        p.standardOutput = handle
        p.standardError = handle
        p.terminationHandler = { [weak self] proc in
            try? handle.write(contentsOf: Data("[launcher] game exited with code \(proc.terminationStatus)\n".utf8))
            try? handle.close()
            Task { @MainActor in
                self?.running = false
                self?.gameProcess = nil
            }
        }
        do {
            try p.run()
            gameProcess = p
            running = true
            lastLogFile = log
        } catch {
            buildError = "Could not start the game: \(error.localizedDescription)"
        }
    }

    func stopGame() { gameProcess?.terminate() }

    // MARK: helpers

    @discardableResult
    func run(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func choose(folder current: String, prompt: String, set: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        if !current.isEmpty { panel.directoryURL = URL(fileURLWithPath: current) }
        if panel.runModal() == .OK, let url = panel.url { set(url.path) }
    }

    func reveal(_ path: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) { try? fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
