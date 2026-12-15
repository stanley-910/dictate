import Foundation

/// What the model wrote and what the rules made of it, for one recording.
struct Transcript: Equatable {
    /// The model's text, before any rule.
    var raw: String
    /// After the text rules: what is delivered, before fitting it to the
    /// cursor and filling in spoken "paste"s.
    var text: String
    /// The config keys of the rules that changed it, in the order they ran.
    var rules: [String] = []
    /// The saved recording (`Recovery`), while it is kept.
    var recording: String?
    /// Length of the audio, and the microphone for a live recording.
    var seconds: Double?
    var input: String?
    /// No words and no sound over the room: nothing was said, rather than said too quietly.
    var silent = false
    /// The model was not resident when the recording stopped: its load was
    /// part of the wait. Nil when not known.
    var cold: Bool?
}

/// Every dictation delivered, one JSON object a line, in
/// ~/.local/state/hum/history.jsonl: the model's text, the text after
/// the rules, what was pasted, which rules changed it, and where it went.
/// For finding what the model or a rule gets wrong (`jq`, DuckDB). Text
/// filled in from the clipboard by a spoken "paste" is not written.
enum History {
    static var url: URL { Recovery.directory.appendingPathComponent("history.jsonl") }

    struct Entry: Codable {
        var time = ISO8601DateFormatter().string(from: Date())
        /// "hotkey", "listen" or "retranscribe".
        var source: String
        var seconds: Double?
        var model: String
        var input: String?
        /// The app's bundle identifier and name.
        var app: String?
        var appName: String?
        /// "paste", "send", "copy", or "copied" when focus moved away.
        var delivery: String
        var raw: String
        var text: String
        /// After fitting to the cursor; absent when the same as `text`.
        var final: String?
        var rules: [String]
        var recording: String?
        /// Stop key to delivery (ms), for the hotkey.
        var latencyMs: Int?

        init(_ t: Transcript, source: String, delivery: String, final: String? = nil, config: Config) {
            self.source = source
            self.delivery = delivery
            model = config.modelURL.deletingPathExtension().lastPathComponent
            raw = t.raw
            text = t.text
            self.final = final == t.text ? nil : final
            rules = t.rules
            recording = t.recording
            seconds = t.seconds.map { ($0 * 10).rounded() / 10 }
            input = t.input
        }
    }

    private static let queue = DispatchQueue(label: "hum.history")

    static func record(_ entry: Entry) {
        queue.async {
            append(entry, to: url)
            if let ms = entry.latencyMs { recent?.add(ms) }
        }
    }

    /// Logs once when the median latency of the last `window` dictations
    /// goes over `budgetMs`, and once when it is back under. On the history queue.
    private static var recent: LatencyWindow?
    static func checkLatency(budgetMs: Int) {
        guard budgetMs > 0 else { return }
        queue.async {
            if recent == nil { recent = LatencyWindow(seed: read(url).compactMap(\.latencyMs)) }
            guard let recent = recent?.values else { return }
            let window = LatencyWindow.limit
            guard recent.count >= window / 2, let median = Latency(Array(recent))?.median else { return }
            let over = median > budgetMs
            if over != overBudget {
                overBudget = over
                log(over ? "latency: median \(median) ms over the last \(recent.count) dictations, over the \(budgetMs) ms budget"
                         : "latency: median \(median) ms, back under the \(budgetMs) ms budget")
            }
        }
    }
    private static var overBudget = false

    static func read(_ url: URL) -> [Entry] {
        guard let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        return data.split(separator: "\n").compactMap { try? decoder.decode(Entry.self, from: Data($0.utf8)) }
    }

    /// Waits for the lines already asked for.
    static func flush() { queue.sync {} }

    static func append(_ entry: Entry, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            var line = try encoder.encode(entry)
            line.append(0x0A)
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } catch {
            log("could not write the history: \(error)")
        }
    }
}

/// Median, 90th percentile and mean of some stop-to-paste times (ms).
struct Latency: Equatable {
    let count, median, p90, mean: Int

    init?(_ ms: [Int]) {
        guard !ms.isEmpty else { return nil }
        let s = ms.sorted()
        count = s.count
        median = s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        p90 = s[min(s.count - 1, Int((Double(s.count) * 0.9).rounded(.up)) - 1)]
        mean = s.reduce(0, +) / s.count
    }

    /// `hum stats`: by period, then by recording length, then the
    /// budget check over the last `window`. Returns the text and whether
    /// the budget holds.
    static func report(_ entries: [History.Entry], now: Date = Date(), budgetMs: Int, window: Int = 20) -> (String, Bool) {
        let iso = ISO8601DateFormatter()
        let timed = entries.compactMap { e -> (Date, Double, Int)? in
            guard let ms = e.latencyMs, let t = iso.date(from: e.time) else { return nil }
            return (t, e.seconds ?? 0, ms)
        }
        guard !timed.isEmpty else { return ("no dictations with a latency yet\n", true) }
        func row(_ label: String, _ ms: [Int]) -> String {
            guard let l = Latency(ms) else { return "" }
            return label.padding(toLength: 14, withPad: " ", startingAt: 0)
                + "\(l.count)".leftPad(6) + "\(l.median)".leftPad(8) + "\(l.p90)".leftPad(8) + "\(l.mean)".leftPad(8) + "\n"
        }
        var out = "stop key to paste, ms     n  median     p90    mean\n"
        for (label, days) in [("last day", 1.0), ("last 7 days", 7), ("last 30 days", 30)] {
            out += row(label, timed.filter { now.timeIntervalSince($0.0) <= days * 86400 }.map(\.2))
        }
        out += row("all", timed.map(\.2))
        out += "by length\n"
        for (label, lo, hi) in [("under 10 s", 0.0, 10.0), ("10-60 s", 10, 60), ("over 60 s", 60, .infinity)] {
            out += row("  " + label, timed.filter { $0.1 >= lo && $0.1 < hi }.map(\.2))
        }
        guard budgetMs > 0, let last = Latency(timed.suffix(window).map(\.2)) else { return (out, true) }
        let ok = last.median <= budgetMs
        out += "median of the last \(last.count): \(last.median) ms, budget \(budgetMs) ms: \(ok ? "ok" : "OVER")\n"
        return (out, ok)
    }
}

private extension String {
    func leftPad(_ n: Int) -> String { String(repeating: " ", count: max(0, n - count)) + self }
}

/// Owned by the history queue. Seeded once after the first timed append.
struct LatencyWindow {
    static let limit = 20
    private(set) var values: [Int]

    init(seed: [Int]) { values = Array(seed.suffix(Self.limit)) }

    mutating func add(_ ms: Int) {
        if values.count == Self.limit { values.removeFirst() }
        values.append(ms)
    }
}
