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
}

/// Every dictation delivered, one JSON object a line, in
/// ~/.local/state/dictate/history.jsonl: the model's text, the text after
/// the rules, what was pasted, which rules changed it, and where it went.
/// For finding what the model or a rule gets wrong (`jq`, DuckDB). Text
/// filled in from the clipboard by a spoken "paste" is not written.
enum History {
    static var url: URL { Recovery.directory.appendingPathComponent("history.jsonl") }

    struct Entry: Encodable {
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

    private static let queue = DispatchQueue(label: "dictate.history")

    static func record(_ entry: Entry) {
        queue.async { append(entry, to: url) }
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
