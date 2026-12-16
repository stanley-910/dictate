import Foundation
import Testing
@testable import hum

struct SetupTests {
    func file() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("hum-setup-\(UUID().uuidString)/config.json")
    }

    func read(_ url: URL) throws -> [String: JSONValue] {
        guard case .object(let o) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)) else { return [:] }
        return o
    }

    @Test func valuesParseAsJSONElseText() {
        guard case .bool(true) = Setup.value("true") else { Issue.record("true"); return }
        guard case .number(0.4) = Setup.value("0.4") else { Issue.record("0.4"); return }
        guard case .null = Setup.value("null") else { Issue.record("null"); return }
        guard case .string("control+space") = Setup.value("control+space") else { Issue.record("text"); return }
        guard case .string("~/m.gguf") = Setup.value("~/m.gguf") else { Issue.record("path"); return }
        guard case .array = Setup.value(#"["a","b"]"#) else { Issue.record("array"); return }
    }

    @Test func nullPutsAChoiceBackToDefault() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"pillWave": "bars"}"#.utf8).write(to: url)
        try Setup.set("pillWave", to: .null, in: url)
        try Setup.set("appearance", to: .null, in: url)
        let c = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        #expect(c.pillWave == .mosaic && c.appearance == .system)
    }

    @Test func setsOneKeyAndKeepsTheRest() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"futureKey": 1, "hotkey": "fn"}"#.utf8).write(to: url)
        try Setup.set("model", to: .string("~/x.gguf"), in: url)
        try Setup.set("language", to: .null, in: url)
        let o = try read(url)
        guard case .string("~/x.gguf") = o["model"], case .null = o["language"], case .string("fn") = o["hotkey"],
              case .number(1) = o["futureKey"] else { Issue.record("\(o)"); return }
    }

    @Test(arguments: [
        ("nope", JSONValue.number(1)),
        ("holdToTalkAfterSeconds", .string("soon")),
        ("mode", .string("sideways")),
        ("pillWave", .string("sparkles")),
        ("pillCorners", .number(3)),
        ("appearance", .string("sepia")),
        ("pillTransparency", .number(400)),
    ])
    func refusesWhatConfigWouldNotRead(_ key: String, _ value: JSONValue) throws {
        let url = file()
        #expect(throws: Setup.SetError.self) { try Setup.set(key, to: value, in: url) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: [
        (["x ready: control+space (toggle), model m.gguf"], Setup.LogState(ready: true)),
        (["x waiting for Accessibility: System Settings"], Setup.LogState(waitingForAccessibility: true)),
        // A later launch that is still waiting outweighs an earlier ready.
        (["x ready: control+space", "x Accessibility not granted yet; approve"], Setup.LogState(waitingForAccessibility: true)),
        (["x waiting for Accessibility", "x ready: fn (toggle)"], Setup.LogState(ready: true)),
        (["x waiting for Accessibility", "x microphone access denied"],
         Setup.LogState(waitingForAccessibility: true, micDenied: true)),
        ([], Setup.LogState()),
    ])
    func readsPermissionsFromTheLog(_ lines: [String], _ state: Setup.LogState) {
        #expect(Setup.logState(lines.map { Substring($0) }) == state)
    }
}

struct ModelDefaultTests {
    static let v2 = (Config.defaultModel as NSString).expandingTildeInPath
    static let v1 = (Config.previousDefaultModel as NSString).expandingTildeInPath

    @Test(arguments: [
        // Transcribe 2 there: it.
        ([v2, v1], v2),
        // An install from before 2, with no model key: keeps the old model.
        ([v1], v1),
        // Neither: the default, so the missing-model message names 2.
        ([], v2),
    ])
    func defaultFallsBackToThePreviousModel(_ present: [String], _ expected: String) {
        let url = Config.resolveModel(Config.defaultModel) { present.contains($0) }
        #expect(url.path == expected)
    }

    @Test func aModelSetInTheConfigIsNeverSwapped() {
        let mine = "~/models/mine.gguf"
        let url = Config.resolveModel(mine) { $0 == ModelDefaultTests.v1 }
        #expect(url.path == ("~/models/mine.gguf" as NSString).expandingTildeInPath)
        // Naming the old default explicitly keeps it even when 2 is there.
        #expect(Config.resolveModel(Config.previousDefaultModel) { _ in true }.path == ModelDefaultTests.v1)
    }

    /// A config written before the rename names ~/.local/share/dictate;
    /// the migration moved the models to ~/.local/share/hum.
    @Test func aModelInTheOldDataFolderIsFoundInTheNewOne() {
        let old = "~/.local/share/dictate/models/cohere-transcribe-2.0-Q8_0.gguf"
        let url = Config.resolveModel(old) { $0 == ModelDefaultTests.v2 }
        #expect(url.path == ModelDefaultTests.v2)
        // Still there (not migrated yet): kept as written.
        let kept = Config.resolveModel(old) { _ in true }
        #expect(kept.path == (old as NSString).expandingTildeInPath)
    }

    /// The quiet-before-stop measurement is off unless the config asks for it.
    @Test func quietBeforeStopIsOptIn() throws {
        #expect(!Config().logQuietBeforeStop)
        #expect(try !JSONDecoder().decode(Config.self, from: Data("{}".utf8)).logQuietBeforeStop)
        #expect(try JSONDecoder().decode(Config.self, from: Data(#"{"logQuietBeforeStop": true}"#.utf8)).logQuietBeforeStop)
        #expect(Config.isKey("logQuietBeforeStop"))
        // Its newer name, which also turns on the stop details.
        #expect(!Config().logsTimingDetails)
        #expect(try JSONDecoder().decode(Config.self, from: Data(#"{"logTimingDetails": true}"#.utf8)).logsTimingDetails)
        #expect(try JSONDecoder().decode(Config.self, from: Data(#"{"logQuietBeforeStop": true}"#.utf8)).logsTimingDetails)
    }

    /// Fillers are removed unless you say otherwise.
    @Test func transcriptStyleIsReadAndDefaultsToClean() throws {
        #expect(Config().transcriptStyle == .clean)
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"transcriptStyle": "clean"}"#.utf8))
        #expect(c.transcriptStyle == .clean)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(Config.self, from: Data(#"{"transcriptStyle": "tidy"}"#.utf8))
        }
    }
}
