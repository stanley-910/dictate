import Foundation
import Testing
@testable import hum

/// Writing Mode: only rules that cannot change a word you said, and the audio
/// cut only at a long pause with its pauses kept whole.
struct WritingModeTests {
    static func config(_ writing: Bool, _ edit: (inout Config) -> Void = { _ in }) -> Config {
        var c = Config()
        c.writingMode = writing
        edit(&c)
        return c
    }

    /// What normal mode rewrites into symbols, writing mode leaves as said.
    @Test(arguments: [
        "Snake case user id is the key.",
        "The file is 5 megabytes.",
        "Bullet apples bullet pears.",
        "Open home slash developer slash hum.",
        "Clear the cash before the deploy.",
        "Copy it and paste it here.",
        "Here is the error. Paste.",
        "Number one, we leave early. Number two, we eat.",
    ])
    func leavesWordsAsSaid(_ said: String) {
        #expect(Self.config(true).postProcess(said) == said)
    }

    /// Normal mode does rewrite those, so the test above means something.
    @Test func normalModeRewrites() {
        let normal = Self.config(false)
        #expect(normal.postProcess("The file is 5 megabytes.") == "The file is 5 MB.")
        #expect(normal.postProcess("Clear the cash before the deploy.") != "Clear the cash before the deploy.")
    }

    /// Sentence rules, your own words and breaks stay.
    @Test func keepsTheNeatRules() {
        let writing = Self.config(true) { c in
            c.dictionary = ["Neovim"]
            c.replacements = [Config.Replacement(from: "gonna", to: "going to")]
        }
        #expect(writing.postProcess("i use neo vim") == "i use Neovim")
        #expect(writing.postProcess("we're gonna win.") == "we're going to win.")
        #expect(writing.postProcess("Dear Sam, new paragraph, thanks for the notes.").contains("\n\n"))
        #expect(writing.postProcess("three things colon first the plan.").contains("three things: first"))
        #expect(writing.postProcess("Apples, pears and plums.") == "Apples, pears, and plums.")
        #expect(writing.postProcess("She said, quote, I'm done, end quote.") == "She said, \"I'm done.\"")
    }

    /// Pauses kept whole, and a piece ends early only at a pause long enough to think in.
    @Test func cutsOnlyAtLongPauses() {
        let writing = Chunker(config: Self.config(true)), normal = Chunker(config: Self.config(false))
        #expect(writing.maxPause == 0 && normal.maxPause > 0)
        #expect(writing.pause == Chunker.writingPause && normal.pause == Chunker.eagerPause)
        let room = { (s: Double) in AudioTests.noise(s, amplitude: 0.002) }
        let talk = { (s: Double) in AudioTests.tone(s, amplitude: 0.1) }
        // A phrase pause (0.5 s) past the early-cut start, then a thinking pause (1.4 s).
        let pcm = talk(9) + room(0.5) + talk(4) + room(1.4) + talk(5)
        let n = normal.split(pcm), w = writing.split(pcm)
        #expect(n.count == 2 && abs(Double(n[0].count) / 16_000 - 9.15) < 0.05)
        #expect(w.count == 2 && abs(Double(w[0].count) / 16_000 - 13.8) < 0.05, "\(w.map { Double($0.count) / 16_000 })")
        #expect(w.map(\.count).reduce(0, +) == pcm.count)
        // A breath of 0.7 s in prose is pause enough: a long take still cuts early.
        let breath = talk(9) + room(0.7) + talk(6)
        #expect(writing.split(breath).count == 2)
    }

    /// Normal mode turns a spoken paste into the clipboard; writing mode keeps the word.
    @Test func pasteIsAWord() {
        #expect(Self.config(false).postProcess("Here is the error. Paste.") != "Here is the error. Paste.")
        #expect(Self.config(true).wordRuleInput("Paste.") == "Paste.")
    }

    /// A per-app profile that turns the rewrites back on cannot beat writing mode.
    @Test func profilesCannotTurnRewritesBackOn() throws {
        let profile = try JSONDecoder().decode(Config.Profile.self, from: #"{"codeNotation": true, "units": true, "layout": true, "homophones": true, "paths": true}"#.data(using: .utf8)!)
        let c = Self.config(true) { $0.profiles = ["com.example.app": profile] }
        let t = c.forApp("com.example.app").transcript("The file is 5 megabytes, snake case user id.")
        #expect(t.text == "The file is 5 megabytes, snake case user id.")
    }

    /// Prose keeps the spoken ellipsis and brackets; code's `::` stays off.
    @Test func proseSymbols() {
        let w = Self.config(true)
        #expect(w.postProcess("Wait dot dot dot.") == "Wait...")
        #expect(w.postProcess("The cost open paren in dollars close paren is high.") == "The cost (in dollars) is high.")
        #expect(w.postProcess("Use std double colon vector.") == "Use std double colon vector.")
        #expect(Self.config(false).postProcess("Use std double colon vector.").contains("std::vector"))
    }

    /// Spoken "colon" is still punctuation, but spelled numbers stay words.
    @Test func ratiosStayWords() {
        let out = Self.config(true).postProcess("The ratio is three colon one.")
        #expect(!out.contains("3") && !out.contains("1") && out.contains("three") && out.contains("one"))
        #expect(Self.config(false).postProcess("The ratio is three colon one.").contains("3:1"))
    }

    /// Pauses go to the model whole: nothing is cut out.
    @Test func pausesKeptWhole() {
        let pcm = AudioTests.tone(2, amplitude: 0.1) + AudioTests.noise(3, amplitude: 0.002) + AudioTests.tone(2, amplitude: 0.1)
        #expect(Chunker(config: Self.config(true)).squeeze(pcm) == pcm)
        #expect(Chunker(config: Self.config(false)).squeeze(pcm).count < pcm.count)
    }

    /// The early cut needs a breath, not the gap between phrases.
    @Test(arguments: [(0.5, false), (0.75, true)])
    func pauseThreshold(_ pause: Double, _ cuts: Bool) {
        let pcm = AudioTests.tone(9, amplitude: 0.1) + AudioTests.noise(pause, amplitude: 0.002) + AudioTests.tone(4, amplitude: 0.1)
        #expect((Chunker(config: Self.config(true)).split(pcm).count == 2) == cuts)
    }

    /// A seam probe across a long thinking pause still reaches the words after it.
    @Test func probeReachesPastALongPause() {
        let c = Chunker(config: Self.config(true))
        let before = AudioTests.tone(9, amplitude: 0.1) + AudioTests.noise(0.5, amplitude: 0.002)
        let after = AudioTests.noise(5.5, amplitude: 0.002) + AudioTests.tone(6, amplitude: 0.1)
        let pcm = before + after
        let clip = c.probeClip(at: before.count, threshold: c.threshold(pcm[..<(16_000 * 8)]), { r in Array(pcm[max(0, r.lowerBound)..<min(pcm.count, r.upperBound)]) }, done: true)
        #expect(clip.map { $0.count > before.count / 3 + 6 * 16_000 } == true)
    }

    /// A profile's replacements run once: `reprocess` adds the profile to the
    /// global config itself, so it must be given the global one.
    @Test func profileReplacementsRunOnce() throws {
        let profile = try JSONDecoder().decode(Config.Profile.self, from: #"{"replacements": [{"from": "ok", "to": "ok ok"}]}"#.data(using: .utf8)!)
        var c = Config()
        c.profiles = ["com.example.app": profile]
        let decoded = c.transcript("it is ok")
        #expect(c.reprocess(decoded, for: "com.example.app").text == "it is ok ok")
    }

    @Test func badValueIsRefused() {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Config.self, from: #"{"writingMode": "yes"}"#.data(using: .utf8)!) }
    }

    @Test func reads() throws {
        let on = try JSONDecoder().decode(Config.self, from: #"{"writingMode": true}"#.data(using: .utf8)!)
        #expect(on.writingMode)
        #expect(!(try JSONDecoder().decode(Config.self, from: "{}".data(using: .utf8)!)).writingMode)
    }
}
