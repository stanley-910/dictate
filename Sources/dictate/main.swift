import AppKit
import Foundation
import TranscribeCpp

let args = Array(CommandLine.arguments.dropFirst())

switch args.first {
case "transcribe":
    // dictate transcribe [--live] <file.wav>  — offline check of the model without
    // the mic. --live plays the file in at real time, decoding as a recording does.
    let live = args.dropFirst().first == "--live"
    let files = args.dropFirst().filter { $0 != "--live" }
    guard files.count == 1 else { fail("usage: dictate transcribe [--live] <file.wav>") }
    let config = Config.load()
    do {
        let pcm = try Wav.readMono16k(URL(fileURLWithPath: files[0]))
        let dictation = Dictation(config: config)
        let sem = DispatchSemaphore(value: 0)
        let print: (Result<String, Error>) -> Void = { result in
            switch result {
            case .success(let text): Swift.print(text)
            case .failure(let e): FileHandle.standardError.write("error: \(e)\n".data(using: .utf8)!)
            }
            sem.signal()
        }
        if live {
            let t0 = Date()
            let arrived = { min(pcm.count, Int(Date().timeIntervalSince(t0) * Recorder.targetRate)) }
            let audio = LiveAudio(count: arrived, read: { Array(pcm[$0.clamped(to: 0..<arrived())]) })
            let transcript = dictation.transcriber.begin(audio) { text in log("so far: \(text.split(separator: " ").count) words") }
            Thread.sleep(forTimeInterval: Double(pcm.count) / Recorder.targetRate)
            transcript.finish(pcm) { print($0.map { config.postProcess($0) }) }
        } else {
            dictation.text(from: pcm) { print($0.map(\.text)) }
        }
        sem.wait()
        dictation.shutdown()
    } catch { fail("\(error)") }

case "listen":
    Listen.run(Array(args.dropFirst()))

case "fix":
    // Run dictionary + replacements on text: dictate fix "neo vim and super whisper"
    let config = Config.load()
    let input = args.count > 1 ? args[1...].joined(separator: " ") : String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    print(config.postProcess(input.trimmingCharacters(in: .newlines)))
case "config" where args.dropFirst().first == "set":
    // dictate config set KEY VALUE: one key, checked before it is written.
    guard args.count >= 4 else { fail("usage: dictate config set KEY VALUE") }
    do {
        try Setup.set(args[2], to: Setup.value(args[3...].joined(separator: " ")))
        print("\(args[2]) set in \(Config.path.path)")
    } catch { fail("\(error)") }

case "config":
    print(Config.path.path)
    let config = Config.load()
    if let data = try? JSONEncoder().encode(config), let s = String(data: data, encoding: .utf8) { print(s) }
    if config.modelURL.path != (config.model as NSString).expandingTildeInPath {
        print("model in use: \((config.modelURL.path as NSString).abbreviatingWithTildeInPath) (\(config.model) is not downloaded)")
    }

case "mics":
    let picked = AudioDevices.selectedUID
    let def = AudioDevices.defaultInputDevice()
    for d in AudioDevices.inputDevices() {
        var marks: [String] = []
        if d == def { marks.append("default") }
        if d.uid == picked { marks.append("selected") }
        print("\(d.name)\(marks.isEmpty ? "" : "  [\(marks.joined(separator: ", "))]")\n    uid: \(d.uid)")
    }

case "model":
    Setup.model(args.dropFirst().first)

case "doctor":
    Setup.doctor()

case "setup":
    // Runs the guided installer again from the checkout it was installed from.
    Setup.runScript("setup.sh", Array(args.dropFirst()))

case "update":
    // Rebuilds and reinstalls the newest release, keeping every setting.
    // `dictate update --check` only says whether there is one.
    if args.dropFirst().first == "--check" {
        let sem = DispatchSemaphore(value: 0)
        var latest: Update.Release?
        DispatchQueue.global().async {
            Update.fetchLatest { latest = $0; sem.signal() }
        }
        // fetchLatest answers on main; keep main running until it does.
        while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        guard let latest else { fail("no release found at \(Update.feed.host ?? "GitHub") (offline, or none published yet)") }
        print("this:   \(Update.current)")
        print("latest: \(latest.tag)")
        print(Update.isNewer(latest, than: Update.currentVersion) ? "update: dictate update" : "up to date")
        exit(0)
    }
    Setup.runScript("update.sh", [])

case "uninstall":
    Setup.runScript("uninstall.sh", Array(args.dropFirst()))

case "version":
    print("dictate \(Update.current), transcribe.cpp \(Transcribe.version())")

case "stats":
    // dictate stats — stop-key-to-paste times from the history, and the budget check.
    let config = Config.load()
    let (report, ok) = Latency.report(History.read(History.url), budgetMs: config.latencyBudgetMs)
    print(report, terminator: "")
    exit(ok ? 0 : 1)

case "help", "-h", "--help":
    print("""
    dictate                 run the hotkey daemon
    dictate transcribe FILE transcribe a WAV file (any rate; converted to 16 kHz mono)
    dictate setup           run the guided installer again (model, hotkey, update)
    dictate update          rebuild and reinstall the newest release, keeping settings
            [--check]       only say whether there is a newer release
    dictate uninstall       remove dictate, asking about models, settings and recordings
    dictate doctor          check model, permissions, daemon and microphone
    dictate model [PATH]    load a GGUF (default: the configured one) and say what it is
    dictate config          print config path and effective config
    dictate config set KEY VALUE
                            set one config key (VALUE is JSON or plain text)
    dictate listen          record until speech ends, print the transcript
            [--silence-ms 2000] [--nothing-ms 8000] [--limit-ms 60000] [--levels]
            SIGUSR1 stops it and transcribes what was said; stderr says
            "ready" once the mic is live and "stopped" once it is released
    dictate fix TEXT        apply dictionary and replacements to TEXT
    dictate mics            list input devices
    dictate stats           stop-key-to-paste times; exits 1 over latencyBudgetMs
    dictate version
    """)

default:
    redirectLogIfDetached()
    let config = Config.load()
    // Refuse to run twice: two event taps would both claim the hotkey.
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: "cc.stanleywang.dictate")
        .filter { $0.processIdentifier != me }
    if let other = others.first {
        log("already running as pid \(other.processIdentifier); exiting")
        exit(0)
    }
    let app = NSApplication.shared
    let delegate = DictateApp(config: config)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("\(message)\n".data(using: .utf8)!)
    exit(1)
}

/// Finder/`open` launches send stderr to /dev/null; append to the launchd log
/// instead so every run is traceable.
func redirectLogIfDetached() {
    var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard fcntl(STDERR_FILENO, F_GETPATH, &buf) == 0, String(cString: buf) == "/dev/null" else { return }
    let env = ProcessInfo.processInfo.environment
    let base = env["XDG_STATE_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
    let dir = base.appendingPathComponent("dictate")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fd = open(dir.appendingPathComponent("dictate.log").path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard fd >= 0 else { return }
    dup2(fd, STDOUT_FILENO)
    dup2(fd, STDERR_FILENO)
    close(fd)
}
