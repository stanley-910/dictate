import AppKit
import CoreGraphics
import Testing
@testable import hum

/// The mute key: caught by the tap only while a take runs, the take's look
/// while muted, and the Settings row that binds it.
struct MuteTests {
    /// A key event made for the tap, never posted: nothing is typed anywhere.
    private func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = [], repeating: Bool = false) throws -> CGEvent {
        let e = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
        e.flags = flags
        if repeating { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        return e
    }

    private func listener(taking: Bool, events: @escaping (HotkeyListener.Event) -> Void) throws -> HotkeyListener {
        let l = HotkeyListener(hotkeys: [try #require(Hotkey.parse("control+space"))], handler: events)
        l.muteKey = try #require(Hotkey.parse("option+m"))
        l.capturesEscape = { taking }
        return l
    }

    /// During a take the key goes through to Hum, once per press, and the
    /// app underneath sees neither its press nor its release.
    @Test func reachesHumDuringATake() throws {
        var seen: [HotkeyListener.Event] = []
        let l = try listener(taking: true) { seen.append($0) }
        #expect(l.handle(type: .keyDown, event: try key(46, down: true, flags: .maskAlternate)) == nil)
        #expect(l.handle(type: .keyDown, event: try key(46, down: true, flags: .maskAlternate, repeating: true)) == nil)
        #expect(l.handle(type: .keyUp, event: try key(46, down: false, flags: .maskAlternate)) == nil)
        #expect(seen == [.mute])
    }

    /// Between takes it is an ordinary key: it reaches the app.
    @Test func passesThroughBetweenTakes() throws {
        var seen: [HotkeyListener.Event] = []
        let l = try listener(taking: false) { seen.append($0) }
        #expect(l.handle(type: .keyDown, event: try key(46, down: true, flags: .maskAlternate)) != nil)
        #expect(l.handle(type: .keyUp, event: try key(46, down: false, flags: .maskAlternate)) != nil)
        // The same letter with other modifiers, or none, is not the mute key.
        let m = try listener(taking: true) { seen.append($0) }
        #expect(m.handle(type: .keyDown, event: try key(46, down: true)) != nil)
        #expect(m.handle(type: .keyDown, event: try key(46, down: true, flags: .maskCommand)) != nil)
        #expect(seen.isEmpty)
    }

    /// Muted, the take keeps its clock but goes grey and still: the light and
    /// bars slate, Gaz's heart grey, and nothing to animate once flat.
    @Test func mutedLooksStillAndGrey() {
        #expect(Indicator.takeModes.contains(.muted))
        #expect(PillClock.label(.muted, elapsed: 65, remaining: nil, note: nil) == PillClock.label(.recording, elapsed: 65, remaining: nil, note: nil))
        #expect(PillClock.spoken(.muted, elapsed: 0, remaining: nil, note: nil) == "Muted")
        #expect(PillStyle.tone(.muted).light == PillStyle.slate)
        #expect(PillStyle.tone(.muted).bars == PillStyle.slate)
        // Still waveform: only the clock's second turns over.
        #expect(PillClock.tick(.muted, elapsed: 1.25, moving: false, remaining: nil) == PillClock.tick(.recording, elapsed: 1.25, moving: false, remaining: nil))
        #expect(PillClock.tick(.muted, elapsed: 1.25, moving: false, remaining: nil) != .frames)
        for white in [true, false] {
            let said = Indicator.birdSays(.muted, white: white, note: nil, remaining: nil)
            #expect(said.note == nil)
            #expect(said.heart == PillStyle.BirdTint.grey.color(white: white))
            #expect(said.heart != PillStyle.coral)
        }
    }

    /// Coming back leaves half a second of quiet where the mute was.
    @Test func unmuteLeavesAPause() {
        #expect(Recorder.muteGap.count == Int(Recorder.targetRate / 2))
        #expect(Recorder.muteGap.allSatisfy { $0 == 0 })
    }

    @Test func configReadsTheKey() throws {
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"muteHotkey": "option+m"}"#.utf8))
        #expect(c.muteHotkey == "option+m")
        #expect(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).muteHotkey == nil)
    }
}

@MainActor struct MuteSettingsTests {
    private func model(_ json: String) throws -> SettingsModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hum-mute-\(UUID().uuidString)/config.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
        return SettingsModel(file: url)
    }

    /// A key another row has can't be the mute key, and the mute key can't be
    /// taken by another row: the field says whose it is.
    @Test func sharedKeysAreRefused() throws {
        let m = try model(#"{"muteHotkey": "option+m", "pasteLastHotkey": "option+v"}"#)
        #expect(m.owner(of: "control+space", own: ("Mute", "option+m")) == "Record")
        #expect(m.owner(of: "option+v", own: ("Mute", "option+m")) == "Paste last transcript")
        #expect(m.owner(of: "escape", own: ("Mute", "option+m")) == "Cancel")
        #expect(m.owner(of: "option+m", own: ("Mute", "option+m")) == nil)
        #expect(m.owner(of: "option+m", own: ("Paste last transcript", "option+v")) == "Mute")
    }

    /// The tap swallows the mute key, so a lone modifier can't be it: the
    /// field doesn't take one, rather than saving a key that would never work.
    @Test func loneModifierIsNotTaken() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        let field = ShortcutRecorder(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView?.addSubview(field)
        var landed: [String?] = []
        field.onChange = { landed.append($0) }
        field.keyOnly = true
        field.beginRecording()
        func flags(_ f: NSEvent.ModifierFlags, _ code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0,
                                          context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        }
        field.flagsChanged(with: try flags(.command, 54))  // Right ⌘ down
        field.flagsChanged(with: try flags([], 54))        // and up
        #expect(field.isWaitingForKeys && landed.isEmpty)
    }
}
