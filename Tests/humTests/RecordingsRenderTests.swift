import AppKit
import Testing
@testable import hum

/// Opt-in (`HUM_RECORDINGS_SHOTS`, a folder): the Recordings window and the
/// Teach sheet, filled from made-up recordings, as PNGs.
@Suite(.serialized) @MainActor struct RecordingsRenderTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_RECORDINGS_SHOTS"] != nil))
    func shots() throws {
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["HUM_RECORDINGS_SHOTS"]))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hum-shots-\(UUID().uuidString)")
        Recovery.directoryOverride = dir
        defer { Recovery.directoryOverride = nil; try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: Recovery.recordings, withIntermediateDirectories: true)
        let samples: [(String, String, Double)] = [
            ("lets move the sink to thursday the cube ernetes upgrade can wait", "Let's move the sync to Thursday. The cube ernetes upgrade can wait.", 6.8),
            ("send the deck to jordan before the stand up and cc pria", "Send the deck to Jordan before the stand-up and CC Pria.", 4.2),
            ("remind me to buy oat milk", "Remind me to buy oat milk.", 1.9),
        ]
        var config = Config()
        config.history = true
        for (i, s) in samples.enumerated() {
            let take = Recovery.Take(id: Recovery.Take.formatter.string(from: Date(timeIntervalSinceNow: Double(-600 * (i + 1)))))
            try Wav.write16k([Float](repeating: 0, count: Int(s.2 * 16_000)), to: take.audioURL)
            take.saveText(s.1, newest: i == 0)
            var t = Transcript(raw: s.0, text: s.1, seconds: s.2)
            t.recording = take.id
            History.append(History.Entry(t, source: "hotkey", delivery: "paste", config: config), to: History.url)
        }
        Recovery.flush()
        _ = NSApplication.shared
        let w = RecordingsWindow(config: { config }, retry: { _ in }, paste: { _ in })
        w.show()
        let window = try #require(w.window)
        try snap(window, to: out.appendingPathComponent("recordings.png"))
        // Teach with the caret inside "ernetes": the word is picked for you.
        let text = w.formatted.string as NSString
        let at = text.range(of: "ernetes").location + 2
        w.formatted.setSelectedRange(NSRange(location: at, length: 0))
        w.teach()
        let teach = try #require(w.sheet)
        try snap(try #require(teach.sheet), to: out.appendingPathComponent("teach-open.png"))
        teach.heard.stringValue = "cube ernetes"
        teach.field.stringValue = "Kubernetes"
        teach.update()
        try snap(try #require(teach.sheet), to: out.appendingPathComponent("teach.png"))
        teach.sheet.map { $0.sheetParent?.endSheet($0) }
        window.close()
    }

    private func snap(_ window: NSWindow, to url: URL) throws {
        let view = try #require(window.contentView?.superview)
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}
