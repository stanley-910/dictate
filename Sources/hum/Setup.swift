import AppKit
import Foundation
import TranscribeCpp

/// The commands the installer and a first-time user lean on: `config set`,
/// `model` and `doctor`.
enum Setup {
    enum SetError: Error, CustomStringConvertible {
        case unknownKey(String)
        case badValue(String, String)

        var description: String {
            switch self {
            case .unknownKey(let key): "unknown config key: \(key) (see `hum config` for the keys)"
            case .badValue(let key, let why): "bad value for \(key): \(why)"
            }
        }
    }

    /// What a value typed on the command line means: JSON when it parses as
    /// JSON (`true`, `0.4`, `null`, `["a"]`, `"quoted"`), else the text itself.
    static func value(_ raw: String) -> JSONValue {
        (try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))) ?? .string(raw)
    }

    /// Sets one key of the config file, refusing a key Config does not have
    /// and a value it would not read (the file is left as it was).
    static func set(_ key: String, to value: JSONValue, in file: URL = Config.path) throws {
        guard Config.isKey(key) else { throw SetError.unknownKey(key) }
        // Check the value alone first, so a bad one never reaches the file.
        do {
            let probe = try JSONEncoder().encode(JSONValue.object([key: value]))
            _ = try JSONDecoder().decode(Config.self, from: probe)
        } catch {
            throw SetError.badValue(key, String(describing: error).components(separatedBy: "debugDescription: \"").last?
                .components(separatedBy: "\"").first ?? "\(error)")
        }
        // These read leniently (a bad one falls back), so check them here.
        let choices: [String: [String]] = [
            "pillWave": PillLook.Wave.allCases.map(\.rawValue), "pillCorners": PillLook.Corners.allCases.map(\.rawValue),
            "appearance": Config.Appearance.allCases.map(\.rawValue), "appIcon": Config.AppIconChoice.allCases.map(\.rawValue),
            "birdClock": Config.BirdClock.allCases.map(\.rawValue), "birdSide": Config.BirdSide.allCases.map(\.rawValue),
            "menuBarIcon": Config.MenuBarIconChoice.allCases.map(\.rawValue),
        ]
        // null puts the default back.
        let isNull = if case .null = value { true } else { false }
        if let allowed = choices[key], !isNull {
            guard case .string(let s) = value, allowed.contains(s) else {
                throw SetError.badValue(key, "use one of " + allowed.joined(separator: ", "))
            }
        }
        if key == "pillTransparency", case .number(let n) = value, !PillLook.transparencyRange.contains(n) {
            throw SetError.badValue(key, "use 5 to 80")
        }
        try Config.update(key, in: file) { _ in value }
    }

    /// `hum model [PATH]`: loads a GGUF the way the daemon does and says
    /// what it is. Exits 1 when it will not load.
    static func model(_ path: String?) -> Never {
        let url = path.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? Config.load().modelURL
        print("path:    \(url.path)")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            fail("not found. Get one with: hum setup")
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        print("size:    \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
        quietLibrary()
        let result: Result<[String], Error> = Result {
            let t0 = Date()
            // Scoped: the model must be freed before exit, or Metal aborts.
            let m = try Model(path: url.path, options: ModelOptions(backend: .auto))
            var lines = ["model:   \(m.arch)\(m.variant.isEmpty ? "" : " \(m.variant)")",
                         "runs on: \(placement(m))",
                         "loaded:  \(Int(Date().timeIntervalSince(t0) * 1000)) ms"]
            if m.backend == "cpu" { lines.append("note:    running on the CPU, so decoding will be slow") }
            return lines
        }
        switch result {
        case .success(let lines): lines.forEach { print($0) }; exit(0)
        case .failure(let error): fail("does not load: \(error)")
        }
    }

    /// "GPU (Metal)" or "CPU".
    static func placement(_ m: Model) -> String {
        m.backend == "cpu" ? "CPU" : m.backend.hasPrefix("MTL") || m.backend == "metal" ? "GPU (Metal)" : m.backend
    }

    /// The library's load chatter is for debugging; only errors get through.
    static func quietLibrary() {
        Transcribe.setLogHandler { level, message in
            if level == .error { FileHandle.standardError.write(Data("\(message)\n".utf8)) }
        }
    }

    /// One line of `doctor`.
    struct Check {
        enum State: String { case ok = "ok", warn = "!!", bad = "XX" }
        var state: State
        var label: String
        var detail: String
        var fix: String? = nil
    }

    /// What the daemon's log says since it last started: Accessibility is
    /// granted once a "ready:" line follows the start, the microphone is
    /// denied when it says so.
    struct LogState: Equatable {
        var ready = false
        var waitingForAccessibility = false
        var micDenied = false
    }

    static func logState(_ lines: [Substring]) -> LogState {
        // Each launch logs the model or the wait for Accessibility first;
        // look only from the last "ready:" or wait, whichever is later.
        var s = LogState()
        for line in lines {
            if line.contains(" ready: ") { s.ready = true; s.waitingForAccessibility = false }
            else if line.contains("waiting for Accessibility") || line.contains("Accessibility not granted yet") {
                s.ready = false; s.waitingForAccessibility = true
            }
            if line.contains("microphone access denied") { s.micDenied = true }
            if line.contains(" ready: ") { s.micDenied = false }
        }
        return s
    }

    static var logURL: URL {
        let base = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
        return base.appendingPathComponent("hum/hum.log")
    }

    static func doctor() -> Never {
        var checks: [Check] = []
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        // Config
        let cfgPath = Config.path
        if let data = try? Data(contentsOf: cfgPath) {
            do {
                _ = try JSONDecoder().decode(Config.self, from: data)
                checks.append(Check(state: .ok, label: "config", detail: cfgPath.path))
            } catch {
                checks.append(Check(state: .bad, label: "config", detail: "\(cfgPath.path) does not parse; defaults are used",
                                    fix: "fix the JSON, or move it aside"))
            }
        } else {
            checks.append(Check(state: .ok, label: "config", detail: "none (defaults)"))
        }
        let config = Config.load()

        // Model
        let modelPath = config.modelURL.path
        if !FileManager.default.fileExists(atPath: modelPath) {
            checks.append(Check(state: .bad, label: "model", detail: "missing: \(modelPath)",
                                fix: "run the installer again to download one, or: hum config set model /path/to/model.gguf"))
        } else {
            quietLibrary()
            do {
                let (arch, on, gpu) = try { () throws -> (String, String, Bool) in
                    let m = try Model(path: modelPath, options: ModelOptions(backend: .auto))
                    return (m.arch, Setup.placement(m), m.backend != "cpu")
                }()
                checks.append(Check(state: gpu ? .ok : .warn, label: "model",
                                    detail: "\(arch) on \(on): \((modelPath as NSString).abbreviatingWithTildeInPath)",
                                    fix: gpu ? nil : "running on the CPU; expect slow decoding"))
            } catch {
                checks.append(Check(state: .bad, label: "model", detail: "does not load: \(error)",
                                    fix: "pick another model: run the installer again"))
            }
        }

        // App and daemon
        let app = "\(home)/Applications/Hum.app"
        checks.append(FileManager.default.fileExists(atPath: app)
            ? Check(state: .ok, label: "app", detail: "~/Applications/Hum.app")
            : Check(state: .bad, label: "app", detail: "not installed", fix: "run the installer"))
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "cc.stanleywang.hum")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if let pid = running.first?.processIdentifier {
            checks.append(Check(state: .ok, label: "daemon", detail: "running (pid \(pid))"))
        } else {
            checks.append(Check(state: .bad, label: "daemon", detail: "not running", fix: "open ~/Applications/Hum.app"))
        }

        // Permissions, as the daemon last logged them.
        let lines = (try? String(contentsOf: logURL, encoding: .utf8))?.split(separator: "\n").suffix(2000) ?? []
        let state = logState(Array(lines))
        if state.ready {
            checks.append(Check(state: .ok, label: "hotkey", detail: "listening for \(config.hotkey) (Accessibility granted)"))
        } else if state.waitingForAccessibility {
            checks.append(Check(state: .bad, label: "hotkey", detail: "waiting for Accessibility",
                                fix: "System Settings > Privacy & Security > Accessibility: turn on Hum"))
        } else {
            checks.append(Check(state: .warn, label: "hotkey", detail: "nothing logged yet (\(logURL.path))"))
        }
        if state.micDenied {
            checks.append(Check(state: .bad, label: "microphone", detail: "access denied",
                                fix: "System Settings > Privacy & Security > Microphone: turn on Hum"))
        }
        if let mic = AudioDevices.defaultInputDevice() {
            checks.append(Check(state: .ok, label: "input", detail: AudioDevices.selectedUID.flatMap { uid in
                AudioDevices.inputDevices().first { $0.uid == uid }?.name } ?? mic.name))
        } else {
            checks.append(Check(state: .bad, label: "input", detail: "no input device", fix: "connect a microphone"))
        }

        // Start at login
        let plist = "\(home)/Library/LaunchAgents/cc.stanleywang.hum.plist"
        checks.append(FileManager.default.fileExists(atPath: plist)
            ? Check(state: .ok, label: "login", detail: "starts at login")
            : Check(state: .ok, label: "login", detail: "does not start at login (run the installer to turn it on)"))

        for c in checks {
            print("[\(c.state.rawValue)] \(c.label.padding(toLength: 10, withPad: " ", startingAt: 0)) \(c.detail)")
            if let fix = c.fix { print("     \(String(repeating: " ", count: 10)) -> \(fix)") }
        }
        exit(checks.contains { $0.state == .bad } ? 1 : 0)
    }
}

extension Setup {
    /// Where the installer keeps the checkout it built from.
    static var dataDir: URL {
        let base = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        return base.appendingPathComponent("hum")
    }

    /// `hum setup` / `hum uninstall`: the script of that name in
    /// the checkout the installer recorded.
    static func runScript(_ name: String, _ args: [String]) -> Never {
        let note = dataDir.appendingPathComponent("source")
        let src = (try? String(contentsOf: note, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let src, FileManager.default.fileExists(atPath: "\(src)/scripts/\(name)") else {
            fail("""
            no checkout recorded in \(note.path). Install again with:
              curl -fsSL https://raw.githubusercontent.com/stanley-910/hum/main/install.sh | sh
            """)
        }
        let argv = ["/bin/bash", "\(src)/scripts/\(name)"] + args
        let cargs = argv.map { strdup($0) } + [nil]
        execv("/bin/bash", cargs)
        fail("could not run \(src)/scripts/\(name)")
    }
}
