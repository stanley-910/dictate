import Foundation
import Testing
@testable import hum

/// What a new install starts with, and that an existing setup is never touched.
@MainActor struct NewInstallTests {
    static func paths() -> (config: URL, marker: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("new-install-\(UUID())")
        return (dir.appendingPathComponent("hum/config.json"), dir.appendingPathComponent("state/ask-screen-recording"))
    }

    @Test func defaults() {
        let c = Config()
        #expect(c.pillWave == .mosaic && c.pillCorners == .capsule && c.pillTransparency == 30 && c.pillFont == "Charter")
        #expect(c.indicator && c.pillBird && c.birdClock == .always && c.birdMatchesBackground)
        #expect(c.menuBarIcon == .waveform && c.appIcon == .system)
        #expect(c.hotkey == "control+space" && c.doubleTapControlCancels && c.sounds && !c.muteSpeakersWhileRecording)
        #expect(c.checkForUpdates && c.transcriptStyle == .clean && !c.writingMode)
        #expect(c.endPeriod && c.oxfordComma && c.codeNotation && c.units && c.quotes)
        #expect(c.restoreClipboard && c.restoreClipboardAfterSeconds == 1.5)
        // An update keeps an existing setup's recordings and history.
        #expect(c.keepRecordings == 5 && c.history)
    }

    /// Charter unless set; "system" picks the system font and stays picked.
    @Test func fontDefaultsToCharter() throws {
        let read = { (json: String) in try JSONDecoder().decode(Config.self, from: Data(json.utf8)).pillFont }
        #expect(try read("{}") == "Charter")
        #expect(try read(#"{"pillFont": null}"#) == "Charter")
        #expect(try read(#"{"pillFont": "system"}"#) == nil)
        #expect(try read(#"{"pillFont": "Menlo"}"#) == "Menlo")
    }

    @Test func starterIsWrittenOnceAndOnlyWhenNew() throws {
        let (url, marker) = Self.paths()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(Config.writeStarterIfNew(at: url, askMarker: marker))
        #expect(FileManager.default.fileExists(atPath: marker.path))
        let c = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        #expect(c.keepRecordings == 0 && !c.history && c.dictionary == ["Kubernetes"])
        #expect(c.postProcess("I drew it in Excalibur") .hasSuffix("Excalidraw"))
        #expect(c.postProcess("nice one winky face").hasSuffix(";)"))
        #expect(c.cheatSheet.contains("winky face"))
        // Already there: left alone, and no ask.
        try FileManager.default.removeItem(at: marker)
        try Data(#"{"history": true}"#.utf8).write(to: url)
        #expect(!Config.writeStarterIfNew(at: url, askMarker: marker))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(try JSONDecoder().decode(Config.self, from: Data(contentsOf: url)).history)
    }

    @Test(arguments: [(true, true, RecordingLook.bird), (true, false, .pill), (false, true, .nothing), (false, false, .nothing)])
    func oneRecordingLook(_ indicator: Bool, _ bird: Bool, _ look: RecordingLook) {
        var c = Config()
        c.indicator = indicator
        c.pillBird = bird
        #expect(RecordingLook(c) == look)
    }
}
