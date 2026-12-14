import Foundation
import Testing
@testable import dictate

struct HistoryTests {
    @Test func namesTheRulesThatChangedIt() {
        var c = Config()
        c.casing = .sentence
        let t = c.transcript("i need eggs, milk and bread semicolon then home")
        #expect(t.raw == "i need eggs, milk and bread semicolon then home")
        #expect(t.text == "I need eggs, milk, and bread; then home")
        #expect(t.rules == ["punctuation", "oxfordComma", "casing"])
    }

    @Test func noRulesWhenNothingChanged() {
        #expect(Config().transcript("Hello there.").rules == [])
    }

    @Test func spokenPasteKeepsThePlaceholder() {
        let t = Config().transcript("Here is the error. Paste. And that is what I see.")
        #expect(t.text.contains(ClipboardHistory.placeholder))
        #expect(t.rules.contains("paste"))
    }

    @Test func appendsOneJSONLinePerEntry() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.jsonl")
        var c = Config()
        c.casing = .sentence
        var t = c.transcript("apples, pears and plums")
        t.seconds = 2.345
        History.append(History.Entry(t, source: "hotkey", delivery: "paste", final: t.text, config: Config()), to: url)
        History.append(History.Entry(t, source: "listen", delivery: "stdout", final: "Apples, pears, and plums ", config: Config()), to: url)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        let first = try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as! [String: Any]
        #expect(first["raw"] as? String == "apples, pears and plums")
        #expect(first["text"] as? String == "Apples, pears, and plums")
        #expect(first["final"] == nil)
        #expect(first["seconds"] as? Double == 2.3)
        #expect(first["rules"] as? [String] == ["oxfordComma", "casing"])
        let second = try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as! [String: Any]
        #expect(second["final"] as? String == "Apples, pears, and plums ")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}

struct LatencyTests {
    @Test func summary() {
        let three = Latency([300, 100, 200])!
        #expect(three.count == 3 && three.median == 200 && three.p90 == 300 && three.mean == 200)
        let ten = Latency(Array(stride(from: 100, through: 1000, by: 100)))!
        #expect(ten.median == 550)
        #expect(ten.p90 == 900)
        #expect(Latency([Int]()) == nil)
    }

    private func entry(_ ms: Int?, secondsAgo: Double, length: Double, now: Date) -> History.Entry {
        var e = History.Entry(Transcript(raw: "hi", text: "hi", seconds: length), source: "hotkey", delivery: "paste", config: Config())
        e.time = ISO8601DateFormatter().string(from: now.addingTimeInterval(-secondsAgo))
        e.latencyMs = ms
        return e
    }

    @Test func reportByPeriodAndLength() {
        let now = Date()
        let entries = [
            entry(400, secondsAgo: 60, length: 5, now: now),
            entry(600, secondsAgo: 3 * 86400, length: 30, now: now),
            entry(2000, secondsAgo: 40 * 86400, length: 120, now: now),
            entry(nil, secondsAgo: 30, length: 5, now: now),
        ]
        let (text, ok) = Latency.report(entries, now: now, budgetMs: 1000)
        #expect(text.contains("last day           1     400"))
        #expect(text.contains("last 7 days        2     500"))
        #expect(text.contains("all                3     600"))
        #expect(text.contains("  over 60 s        1    2000"))
        #expect(ok)
        #expect(Latency.report(entries, now: now, budgetMs: 500).1 == false)
        #expect(Latency.report(entries, now: now, budgetMs: 0).1)
    }

    @Test func entriesRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.jsonl")
        var e = entry(321, secondsAgo: 0, length: 2, now: Date())
        e.app = "com.example"
        History.append(e, to: url)
        let back = History.read(url)
        #expect(back.count == 1)
        #expect(back.first?.latencyMs == 321)
        #expect(back.first?.app == "com.example")
    }
}

struct LatencyWindowTests {
    @Test func rollingMedianMatchesFullHistory() {
        for count in [0, 5, 20, 250] {
            var all = Array(0..<count)
            var window = LatencyWindow(seed: all)
            for ms in (1...60).reversed() {
                #expect(window.values == Array(all.suffix(20)))
                window.add(ms)
                all.append(ms)
            }
        }
    }
}
