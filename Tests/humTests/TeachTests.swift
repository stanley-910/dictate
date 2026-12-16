import AppKit
import Testing
@testable import hum

struct TeachTests {
    static func config(dictionary: [String] = [], replacements: [(String, String)] = []) -> Config {
        var c = Config()
        c.dictionary = dictionary
        c.replacements = replacements.map { Config.Replacement(from: $0.0, to: $0.1) }
        return c
    }

    @Test(arguments: [
        ("neo vim", "Neovim", Teach.Edit.dictionary("Neovim")),
        ("Neo-Vim", "Neovim", .dictionary("Neovim")),
        (" G G U F ", "GGUF", .dictionary("GGUF")),
        ("cube cuddle", "kubectl", .replacement(from: "cube cuddle", to: "kubectl")),
        ("pie", "Pi", .replacement(from: "pie", to: "Pi")),
        ("super whisper", "Superwhisper", .dictionary("Superwhisper")),
        // Under dictionaryThreshold (78%): a term would not catch it.
        ("super base", "Supabase", .replacement(from: "super base", to: "Supabase")),
    ])
    func plansAnEdit(_ selection: String, _ correct: String, _ edit: Teach.Edit) {
        #expect(Teach.plan(selection: selection, correct: correct, config: Config()) == .success(edit))
    }

    @Test(arguments: [
        ("", "Neovim", Teach.Refusal.empty),
        ("neo vim", "  ", .empty),
        ("Neovim", "Neovim", .identical),
        ("neo vim", "Neovim", .alreadyPresent),
        ("pie", "Pi", .alreadyPresent),
        ("pie", "Pie chart", .conflicts("Pi")),
        ("c++", "C++", .unmatchable),
    ])
    func refusesAnEdit(_ selection: String, _ correct: String, _ refusal: Teach.Refusal) {
        let c = Self.config(dictionary: ["Neovim"], replacements: [("pie", "Pi")])
        #expect(Teach.plan(selection: selection, correct: correct, config: c) == .failure(refusal))
    }

    @Test func plannedEditTurnsTheSelectionIntoTheSpelling() throws {
        for (said, correct) in [("neo vim", "Neovim"), ("cube cuddle", "kubectl"), ("pie", "Pi")] {
            let edit = try Teach.plan(selection: said, correct: correct, config: Config()).get()
            #expect(edit.applied(to: Config()).postProcess("try \(said) now") == "try \(correct) now")
        }
    }

    static func entries(_ raws: [String]) -> [History.Entry] {
        raws.map { History.Entry(Transcript(raw: $0, text: $0), source: "hotkey", delivery: "paste", config: Config()) }
    }

    @Test func previewListsTheChangedDictationsNewestFirst() {
        let entries = Self.entries(["I use neo vim daily", "hello there", "open neo vim again", "nothing here"])
        let p = Teach.preview(edit: .dictionary("Neovim"), config: Config(), entries: entries)
        #expect(p.fromHistory)
        #expect(p.scanned == 4)
        #expect(p.changes == [Teach.Change(before: "open neo vim again", after: "open Neovim again"),
                              Teach.Change(before: "I use neo vim daily", after: "I use Neovim daily")])
        #expect(p.summary == "Changes 2 of the last 4 dictations")
    }

    @Test func previewLooksAtTheNewestOnly() {
        let entries = Self.entries(["neo vim old"] + Array(repeating: "hello", count: 5))
        let p = Teach.preview(edit: .dictionary("Neovim"), config: Config(), entries: entries, limit: 5)
        #expect(p.scanned == 5)
        #expect(p.changes.isEmpty)
    }

    @Test func previewSkipsOnlyDictationsTheEditCannotChange() {
        var config = Config()
        config.casing = .lower
        config.dictionary = ["Kubernetes"]
        config.replacements = [Config.Replacement(from: "cube cuddle", to: "kubectl")]
        let raws = ["I use neo vim daily, ok", "cube cuddle and neo vim", "Neo Vim. Neo vim!", "hello", "kuber netties neo vim"]
        let own = "run neo vim now"
        for edit in [Teach.Edit.dictionary("Neovim"), .replacement(from: "neo vim", to: "nvim"), .dictionary("Kubectl")] {
            let after = edit.applied(to: config)
            func full(_ raw: String) -> Teach.Change? {
                let c = Teach.Change(before: config.transcript(raw).text, after: after.transcript(raw).text)
                return c.before == c.after ? nil : c
            }
            let scan = Teach.Scan(config: config, entries: Self.entries(raws), own: own)
            for _ in 0..<2 {
                let p = scan.preview(edit)
                #expect(p.changes == raws.reversed().compactMap(full))
                #expect(p.own == full(own))
            }
        }
    }

    @Test func previewWithoutHistoryCoversTheRecordingOnly() {
        let p = Teach.preview(edit: .replacement(from: "cube cuddle", to: "kubectl"), config: Config(), entries: [],
                              own: "run cube cuddle get pods")
        #expect(!p.fromHistory)
        #expect(p.scanned == 0)
        #expect(p.own == Teach.Change(before: "run cube cuddle get pods", after: "run kubectl get pods"))
        #expect(p.summary == "History off: this recording only")
        let none = Teach.preview(edit: .dictionary("Neovim"), config: Config(), entries: [], own: "hello")
        #expect(none.own == nil)
        #expect(none.summary == "History off: no change to this recording")
    }

    // MARK: Saving

    static func file(_ json: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("config.json")
        try Data(json.utf8).write(to: url)
        return url
    }

    static func object(_ url: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    @Test func savingATermKeepsEveryOtherKey() throws {
        let url = try Self.file(#"{"dictionary": ["Ghostty"], "hotkey": "fn", "dictionaryThreshold": 0.8, "future": {"x": [1, null]}}"#)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try Teach.Edit.dictionary("Neovim").save(to: url)
        try Teach.Edit.dictionary("neovim").save(to: url)
        let o = try Self.object(url)
        #expect(o["dictionary"] as? [String] == ["Ghostty", "Neovim"])
        #expect(o["hotkey"] as? String == "fn")
        #expect(try String(contentsOf: url, encoding: .utf8).contains("\"dictionaryThreshold\" : 0.8,"))
        #expect((o["future"] as? [String: Any])?["x"] != nil)
    }

    @Test func savingAReplacementAppendsIt() throws {
        let url = try Self.file(#"{"replacements": [{"from": "a+", "to": "b", "regex": true}]}"#)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try Teach.Edit.replacement(from: "cube cuddle", to: "kubectl").save(to: url)
        let c = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        #expect(c.replacements.map(\.from) == ["a+", "cube cuddle"])
        #expect(c.replacements[0].regex == true)
        #expect(c.replacements[1].to == "kubectl")
    }

    @Test func savingFollowsTheSymlink() throws {
        let url = try Self.file(#"{"hotkey": "fn"}"#)
        let link = url.deletingLastPathComponent().appendingPathComponent("link.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        try Teach.Edit.dictionary("Neovim").save(to: link)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil)
        #expect(try Self.object(url)["dictionary"] as? [String] == ["Neovim"])
    }

    @Test func savingRefusesAFileThatDoesNotParse() throws {
        let url = try Self.file(#"{"hotkey": "fn",,}"#)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(throws: (any Error).self) { try Teach.Edit.dictionary("Neovim").save(to: url) }
        #expect(try String(contentsOf: url, encoding: .utf8) == #"{"hotkey": "fn",,}"#)
    }

    @Test func savingRefusesAKeyThatIsNotAList() throws {
        let url = try Self.file(#"{"dictionary": "Neovim"}"#)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(throws: (any Error).self) { try Teach.Edit.dictionary("kubectl").save(to: url) }
    }

    /// Teach takes whole words: a caret, a half-picked word or picked
    /// punctuation and spaces at the ends all become the words there.
    @Test(arguments: [
        // text, picked (location, length), words taken
        ("The cube ernetes upgrade.", 11, 0, "ernetes"),
        ("The cube ernetes upgrade.", 6, 6, "cube ernetes"),
        ("The cube ernetes upgrade.", 3, 6, "cube"),
        ("The cube ernetes upgrade.", 16, 9, "upgrade"),
        ("Book the stand-up now", 10, 0, "stand-up"),
        ("It's fine", 1, 0, "It's"),
        ("Move it, then", 7, 0, "it"),
        ("Hi  there", 3, 0, ""),
        ("", 0, 0, ""),
    ])
    func picksWholeWords(_ text: String, _ location: Int, _ length: Int, _ words: String) {
        let r = Teach.wordRange(in: text, around: NSRange(location: location, length: length))
        #expect((text as NSString).substring(with: r) == words)
    }

    @Test func excerptShowsOnlyTheWordsThatChangeWithSomeAround() {
        let c = Teach.Change(before: "one two three four five six cube ernetes seven eight nine ten eleven",
                             after: "one two three four five six Kubernetes seven eight nine ten eleven")
        #expect(c.excerpt(context: 3) == Teach.Excerpt(lead: "four five six", removed: "cube ernetes", added: "Kubernetes",
                                                       trail: "seven eight nine", clippedStart: true, clippedEnd: true))
        let short = Teach.Change(before: "neo vim rocks", after: "Neovim rocks")
        #expect(short.excerpt == Teach.Excerpt(lead: "", removed: "neo vim", added: "Neovim", trail: "rocks"))
    }

    @Test func summaryReadsAsPlainWords() {
        #expect(Teach.Edit.dictionary("Neovim").summary == "Adds “Neovim” to Dictionary")
        #expect(Teach.Edit.replacement(from: "pie", to: "Pi").summary == "Replaces “pie” with “Pi”")
    }

    /// The flash after Teach lands on the fixed words, wherever an earlier
    /// fix in the same text moved them.
    @Test func replacedRangesFollowTheEarlierFixes() {
        let r = Teach.replaced([NSRange(location: 20, length: 4), NSRange(location: 4, length: 12)], with: 10)
        #expect(r == [NSRange(location: 4, length: 10), NSRange(location: 18, length: 10)])
    }

    /// Added words are Hum's mint: the pill's own on dark, deeper on light.
    @Test func addedWordsUseTheThemeMint() throws {
        func resolved(_ name: NSAppearance.Name) throws -> NSColor {
            var c = NSColor.clear
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                c = PillStyle.mintText.usingColorSpace(.sRGB) ?? .clear
            }
            return c
        }
        let dark = try resolved(.darkAqua), light = try resolved(.aqua)
        #expect(abs(dark.greenComponent - 0xDC / 255.0) < 0.01)
        #expect(light.greenComponent < dark.greenComponent - 0.2)
        let words = TeachSheet.render([Teach.Excerpt(lead: "the", removed: "cube ernetes", added: "Kubernetes", trail: "upgrade")])
        let at = (words.string as NSString).range(of: "Kubernetes").location
        #expect(words.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor == PillStyle.mintText)
    }
}
