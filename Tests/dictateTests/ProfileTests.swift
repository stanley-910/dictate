import Foundation
import Testing
@testable import dictate

struct ProfileTests {
    static let app = "com.mitchellh.ghostty"

    static func config(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    static let phrases = [
        "I use neo vim daily.",
        "three things colon first the plan semicolon second",
        "apples, pears and plums",
        "O of n log n",
        "Steps, bullet sort, bullet scan.",
        "5 megabytes in 200 milliseconds",
        "she said, quote, I'm done, end quote.",
        "home slash developer slash dictate",
        "the string s, s of i",
        "Here is the error. Paste. And that is what I see.",
    ]

    @Test(arguments: phrases)
    func noProfilesChangeNothing(_ phrase: String) throws {
        let plain = try Self.config(#"{"dictionary": ["Neovim"]}"#)
        let empty = try Self.config(#"{"dictionary": ["Neovim"], "profiles": {}}"#)
        let other = try Self.config(#"{"dictionary": ["Neovim"], "profiles": {"com.other": {"casing": "lower"}}}"#)
        let expected = plain.postProcess(phrase)
        #expect(empty.postProcess(phrase) == expected)
        #expect(empty.forApp(Self.app).postProcess(phrase) == expected)
        #expect(other.forApp(Self.app).postProcess(phrase) == expected)
        #expect(other.forApp(nil).postProcess(phrase) == expected)
        #expect(plain.allowsSend(for: Self.app))
    }

    @Test func everyOverrideApplies() throws {
        let c = try Self.config("""
        {"profiles": {"\(Self.app)": {"casing": "lower", "endPeriod": false, "punctuation": false,
          "codeNotation": false, "codeSpans": true, "oxfordComma": false, "units": false, "layout": false,
          "quotes": false, "paths": false, "homophones": false, "trailingSpace": true, "cursorContext": false}}}
        """).forApp(Self.app)
        let d = Config()
        #expect(c.casing == .lower && d.casing == .model)
        #expect(c.endPeriod == false && d.endPeriod)
        #expect(c.punctuation == false && d.punctuation)
        #expect(c.codeNotation == false && d.codeNotation)
        #expect(c.codeSpans && !d.codeSpans)
        #expect(c.oxfordComma == false && d.oxfordComma)
        #expect(c.units == false && d.units)
        #expect(c.layout == false && d.layout)
        #expect(c.quotes == false && d.quotes)
        #expect(c.paths == false && d.paths)
        #expect(c.homophones == false && d.homophones)
        #expect(c.trailingSpace && !d.trailingSpace)
        #expect(c.cursorContext == false && d.cursorContext)
    }

    @Test(arguments: [
        (#"{"casing": "lower"}"#, "Ship it Now.", "ship it now."),
        (#"{"endPeriod": false}"#, "Ship it now.", "Ship it now"),
        (#"{"punctuation": false}"#, "three things colon first", "three things colon first"),
        (#"{"oxfordComma": false}"#, "apples, pears and plums", "apples, pears and plums"),
        (#"{"units": false}"#, "5 megabytes", "5 megabytes"),
        (#"{"codeSpans": true}"#, "O of n", "`O(n)`"),
        (#"{"replacements": [{"from": "pie", "to": "Pi"}]}"#, "eat pie", "eat Pi"),
    ])
    func overrideChangesTheText(_ profile: String, _ said: String, _ typed: String) throws {
        let c = try Self.config(#"{"profiles": {"\#(Self.app)": \#(profile)}}"#)
        #expect(c.forApp(Self.app).postProcess(said) == typed)
        #expect(c.forApp("com.other").postProcess(said) == Config().postProcess(said))
    }

    @Test func unknownAppIsUnchanged() throws {
        let c = try Self.config(#"{"profiles": {"\#(Self.app)": {"casing": "lower", "dictionary": ["kubectl"]}}}"#)
        let other = c.forApp("com.apple.TextEdit")
        #expect(other.casing == .model)
        #expect(other.dictionary.isEmpty)
        #expect(c.forApp(nil).casing == .model)
    }

    @Test func dictionaryAddsToTheGlobalList() throws {
        let c = try Self.config(#"{"dictionary": ["Neovim"], "profiles": {"\#(Self.app)": {"dictionary": ["kubectl", "neovim"]}}}"#)
        let app = c.forApp(Self.app)
        #expect(app.dictionary == ["Neovim", "kubectl"])
        #expect(app.postProcess("run kube ctl in neo vim") == "run kubectl in Neovim")
        #expect(c.postProcess("run kube ctl in neo vim") == "run kube ctl in Neovim")
    }

    @Test func replacementsRunAfterTheGlobalOnes() throws {
        let c = try Self.config("""
        {"replacements": [{"from": "foo", "to": "bar"}], "profiles": {"\(Self.app)": {"replacements": [{"from": "bar", "to": "baz"}]}}}
        """)
        #expect(c.forApp(Self.app).replacements.map(\.to) == ["bar", "baz"])
        #expect(c.forApp(Self.app).postProcess("foo") == "baz")
        #expect(c.postProcess("foo") == "bar")
    }

    @Test func sendFalseMakesSendAPaste() throws {
        let c = try Self.config(#"{"profiles": {"\#(Self.app)": {"send": false}, "com.other": {"send": true}}}"#)
        #expect(!c.allowsSend(for: Self.app))
        #expect(c.allowsSend(for: "com.other"))
        #expect(c.allowsSend(for: "com.unknown"))
        #expect(c.allowsSend(for: nil))
        #expect(c.delivery(.send, for: Self.app) == .paste)
        #expect(c.delivery(.copy, for: Self.app) == .copy)
        #expect(c.delivery(.send, for: "com.other") == .send)
    }

    @Test func badProfileIsSkipped() throws {
        let c = try Self.config("""
        {"endPeriod": false, "profiles": {"com.bad": {"casing": "shout"}, "com.typo": {"endPeriod": "no"},
          "com.good": {"casing": "lower", "unknownKey": 1}}}
        """)
        #expect(Set(c.profiles.keys) == ["com.good"])
        #expect(c.forApp("com.good").casing == .lower)
        #expect(c.endPeriod == false)
    }

    @Test func profilesThatAreNotAnObjectAreSkipped() throws {
        let c = try Self.config(#"{"casing": "lower", "profiles": ["com.x"]}"#)
        #expect(c.profiles.isEmpty)
        #expect(c.casing == .lower)
    }

    @Test func reprocessKeepsTheRecording() throws {
        let c = try Self.config(#"{"profiles": {"\#(Self.app)": {"casing": "lower"}}}"#)
        var t = c.transcript("Ship It")
        t.recording = "r1"
        t.seconds = 2
        t.input = "mic"
        let out = c.reprocess(t, for: Self.app)
        #expect(out.text == "ship it")
        #expect(out.raw == "Ship It")
        #expect(out.recording == "r1" && out.seconds == 2 && out.input == "mic")
        #expect(c.reprocess(t, for: "com.other") == t)
        #expect(c.reprocess(t, for: nil) == t)
    }

    @Test func profilesSurviveEncoding() throws {
        let c = try Self.config(#"{"profiles": {"\#(Self.app)": {"send": false, "dictionary": ["kubectl"]}}}"#)
        let again = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c))
        #expect(again.profiles[Self.app]?.send == false)
        #expect(again.profiles[Self.app]?.dictionary == ["kubectl"])
    }
}
