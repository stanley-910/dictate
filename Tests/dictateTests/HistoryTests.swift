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
