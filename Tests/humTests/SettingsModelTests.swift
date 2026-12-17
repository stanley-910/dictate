import AppKit
import Combine
import Foundation
import Testing
@testable import hum

/// The Settings window writes through this model; each test gets its own config file.
struct SettingsModelTests {
    func model(_ json: String) throws -> (SettingsModel, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hum-settings-\(UUID().uuidString)/config.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
        return (SettingsModel(file: url), url)
    }

    func read(_ url: URL) throws -> [String: JSONValue] {
        guard case .object(let o) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)) else { return [:] }
        return o
    }

    @Test func writesOneKeyAndKeepsTheRest() throws {
        let (m, url) = try model(#"{"futureKey": 1, "hotkey": "control+space", "modifiers": {"control": "send"}}"#)
        m.set("sounds", false)
        let o = try read(url)
        guard case .bool(false) = o["sounds"], case .number(1) = o["futureKey"], case .string("control+space") = o["hotkey"],
              case .object = o["modifiers"] else { Issue.record("\(o)"); return }
        #expect(m.config.sounds == false)
        #expect(m.problem == nil)
    }

    /// Dragging the pill's text size shows in the preview at once, and is written once, as it is let go.
    @Test func theFontSizeDragIsWrittenOnce() throws {
        let (m, url) = try model(#"{"pillFontSize": 11.5}"#)
        m.draftFontSize = 13
        #expect(m.previewConfig.pillFontSize == 13 && m.config.pillFontSize == 11.5)
        m.commitFontSize()
        guard case .number(13) = try read(url)["pillFontSize"] else { Issue.record("not written"); return }
        #expect(m.draftFontSize == nil && m.config.pillFontSize == 13)
    }

    /// What a phrase gives is worked out once, and again when the settings change.
    @Test func aPhrasesResultFollowsTheSettings() throws {
        let (m, _) = try model(#"{"replacements": []}"#)
        #expect(m.result("say moi") == m.result("say moi"))
        #expect(!m.result("say moi").contains("mwah"))
        m.addReplacement(from: "moi", to: "mwah")
        #expect(m.result("say moi").contains("mwah"))
        // Typing goes to its own object, not the model the whole page watches.
        var pageRedraws = 0
        let watch = m.objectWillChange.sink { pageRedraws += 1 }
        m.drafts.word = "mwah"
        m.drafts.phrase = "say moi"
        #expect(pageRedraws == 0)
        watch.cancel()
    }

    @Test func aRefusedValueLeavesTheFile() throws {
        let (m, url) = try model(#"{"pillWave": "silk"}"#)
        let before = try Data(contentsOf: url)
        m.set("pillWave", "sparkles")
        #expect(try Data(contentsOf: url) == before)
        #expect(m.problem != nil)
        #expect(m.config.pillWave == .silk)
    }

    @Test func aModifierDoesOneThing() throws {
        let (m, _) = try model(#"{"modifiers": {"control": "send", "shift": "copy"}}"#)
        #expect(m.modifier(for: .send) == "control")
        m.setModifier("control", for: .copy)
        #expect(m.modifier(for: .copy) == "control")
        #expect(m.modifier(for: .send) == nil)
        m.setModifier("option", for: .send)
        m.setModifier(nil, for: .copy)
        #expect(m.config.modifiers == ["option": .send])
    }

    @Test func transparencyWritesOnlyWhenLetGo() throws {
        let (m, url) = try model("{}")
        m.dragTransparency(50)
        #expect(m.look.transparency == 50)
        #expect(try read(url)["pillTransparency"] == nil)
        m.commitTransparency()
        guard case .number(50) = try read(url)["pillTransparency"] else { Issue.record("not written"); return }
        // Let go where it started: nothing new is written.
        let (m2, url2) = try model("{}")
        m2.dragTransparency(PillLook().transparency)
        m2.commitTransparency()
        #expect(try read(url2)["pillTransparency"] == nil)
    }

    @Test func aColourResetsOnItsOwn() throws {
        let (m, url) = try model(##"{"pillColors": {"waveform": "#FFD9A0", "recording": "#112233"}}"##)
        m.setColor(\.waveform, nil)
        m.flush()
        guard case .object(let o) = try read(url)["pillColors"] else { Issue.record("colours gone"); return }
        if let w = o["waveform"], case .string = w { Issue.record("waveform still set") }
        guard case .string("#112233") = o["recording"] else { Issue.record("other colour lost: \(o)"); return }
        #expect(m.look.colors.waveform == nil)
    }

    @Test func noColoursIsNull() {
        guard case .null = SettingsModel.json(PillLook.Colors()) else { Issue.record("empty set"); return }
        var c = PillLook.Colors()
        c.waveform = "#FFD9A0"
        guard case .object(let o) = SettingsModel.json(c), case .string("#FFD9A0") = o["waveform"] else { Issue.record("one colour"); return }
    }

    @Test func cheatSheetStartsWithExamples() throws {
        let (m, _) = try model("{}")
        #expect(m.cheatSheet == SettingsModel.starterPhrases)
        let (m2, _) = try model(#"{"cheatSheet": ["hello world"]}"#)
        #expect(m2.cheatSheet == ["hello world"])
    }

    @Test(arguments: [
        ("cohere-transcribe-2-q8_0.gguf", "Cohere Transcribe 2"),
        ("cohere-transcribe-2-q4_k.gguf", "Cohere Transcribe 2 Q4"),
        ("cohere-transcribe-03-2026-q8_0.gguf", "Cohere Transcribe 1"),
        ("my-model.gguf", "my-model"),
    ])
    func modelNames(file: String, name: String) {
        #expect(SettingsModel.modelName(file) == name)
    }

    @Test(arguments: [
        ("control+space", "⌃ Space"),
        ("right_command", "Right ⌘"),
        ("fn", "fn"),
        ("control+option+d", "⌃ ⌥ D"),
    ])
    func shortcutsShowAsMacOSWritesThem(spec: String, shown: String) {
        #expect(ShortcutRecorder.display(spec) == shown)
    }

    /// One keycap per key, a sided modifier kept whole.
    @Test func shortcutsSplitIntoKeycaps() {
        #expect(ShortcutRecorder.parts("control+space") == ["⌃", "Space"])
        #expect(ShortcutRecorder.parts("right_command") == ["Right ⌘"])
        #expect(ShortcutRecorder.parts("option+shift+d") == ["⌥", "⇧", "D"])
    }

    /// A mute left in the old menu-only switch is carried over once, then gone.
    @Test func oldMenuMuteIsTakenOnce() {
        UserDefaults.standard.set(true, forKey: "muteSounds")
        #expect(Config.takeOldMute())
        #expect(!Config.takeOldMute())
        #expect(UserDefaults.standard.object(forKey: "muteSounds") == nil)
    }

    /// Push to talk's wording and empty field follow what holding Record really does.
    @Test func sharedHoldSaysWhatHoldingDoes() {
        var c = Config()
        #expect(ShortcutsPage.sharedHold(c, hold: "0.4") == ("Hold Record past 0.4 s, let go to paste.", "Hold Record"))
        c.hotkey = "right_command"
        #expect(ShortcutsPage.sharedHold(c, hold: "0.4") == ("Hold to talk, let go to paste.", "Set shortcut"))
        c.hotkey = "control+space"
        c.holdToTalkAfterSeconds = 0
        #expect(ShortcutsPage.sharedHold(c, hold: "0") == ("Hold to talk, let go to paste.", "Set shortcut"))
        c.mode = .hold
        #expect(ShortcutsPage.sharedHold(c, hold: "0") == ("Record already talks while you hold it.", "Hold Record"))
    }

    /// The hold time shows under Send or Copy only when its modifier is part of Record's key.
    @Test func holdTimeOnlyOnOverlap() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hum-overlap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = SettingsModel(file: file)
        model.set("hotkey", "control+space")
        model.setModifier("control", for: .send)
        model.setModifier("shift", for: .copy)
        #expect(model.overlapping(.send) == "control")
        #expect(model.overlapping(.copy) == nil)
        model.set("hotkey", "right_command")
        #expect(model.overlapping(.send) == nil)
        model.set("holdHotkey", "control+option+space")
        #expect(model.overlapping(.send) == "control")
        model.set("holdHotkey", nil as String?)
        model.setModifier("command", for: .copy)
        #expect(model.overlapping(.copy) == "command")
        #expect(model.overlapping(.send) == nil)
    }

    /// Cancel keys: Escape by default, added, changed and removed from Settings,
    /// and the first one is the cancel hint by the pill.
    @Test func cancelKeysEdit() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hum-cancel-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = SettingsModel(file: file)
        #expect(model.config.cancelKeys == ["escape"])
        model.setCancelKey("control+shift+v", at: nil)
        model.setCancelKey("control+shift+v", at: nil)
        #expect(model.config.cancelKeys == ["escape", "control+shift+v"])
        model.setCancelKey(nil, at: 0)
        #expect(model.config.cancelKeys == ["control+shift+v"])
        #expect(KeyHints.hints(model.config).last?.spec == "control+shift+v")
        model.setCancelKey("f13", at: 0)
        #expect(model.config.cancelKeys == ["f13"])
        model.setCancelKey(nil, at: 0)
        #expect(KeyHints.hints(model.config).count == 1)
        let decoded = try JSONDecoder().decode(Config.self, from: Data(#"{"cancelKeys": ["option+x"]}"#.utf8))
        #expect(decoded.cancelKeys == ["option+x"])
    }

    /// A key one row has is taken for every other row, but not for itself.
    @Test func ownerOfAKey() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hum-owner-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = SettingsModel(file: file)
        model.set("hotkey", "control+space")
        model.set("pasteLastHotkey", "control+option+v")
        #expect(model.owner(of: "control+space", own: ("Cancel", nil)) == "Record")
        #expect(model.owner(of: "control+space", own: ("Record", "control+space")) == nil)
        #expect(model.owner(of: "escape", own: ("Paste last transcript", "control+option+v")) == "Cancel")
        #expect(model.owner(of: "escape", own: ("Cancel", "escape")) == nil)
        #expect(model.owner(of: "option+control+v", own: ("Push to talk", nil)) == "Paste last transcript")
        #expect(model.owner(of: "control+shift+v", own: ("Cancel", nil)) == nil)
    }

    /// The app file's icon follows App icon, and for System the look Settings would have.
    @Test func appIconFollowsTheTheme() {
        #expect(!SettingsWindow.wantsNight(icon: .paper, appearance: .dark, systemDark: true))
        #expect(SettingsWindow.wantsNight(icon: .night, appearance: .light, systemDark: false))
        #expect(SettingsWindow.wantsNight(icon: .system, appearance: .system, systemDark: true))
        #expect(!SettingsWindow.wantsNight(icon: .system, appearance: .system, systemDark: false))
        #expect(SettingsWindow.wantsNight(icon: .system, appearance: .dark, systemDark: false))
        #expect(!SettingsWindow.wantsNight(icon: .system, appearance: .light, systemDark: true))
    }
}
