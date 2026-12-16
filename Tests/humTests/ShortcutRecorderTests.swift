import AppKit
import Testing
@testable import hum

/// The shortcut field turns the hotkeys off while it waits for keys; it must
/// not keep them off once you leave its window.
@MainActor struct ShortcutRecorderTests {
    @Test func leavingTheWindowEndsTheWait() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        let field = ShortcutRecorder(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        var states: [Bool] = []
        field.onRecording = { states.append($0) }
        window.contentView?.addSubview(field)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20), modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        field.mouseDown(with: click)
        #expect(field.isWaitingForKeys && states == [true])
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(!field.isWaitingForKeys && states == [true, false])
        // Taken out of the window, too.
        field.mouseDown(with: click)
        field.removeFromSuperview()
        #expect(!field.isWaitingForKeys && states == [true, false, true, false])
    }

    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], chars: String = "") throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(code)))
    }

    /// A key another row has is refused and the field keeps waiting; a free one lands.
    @Test func takenKeysAreRefused() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        let field = ShortcutRecorder(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView?.addSubview(field)
        var landed: [String?] = []
        field.onChange = { landed.append($0) }
        field.isTaken = { $0 == "control+space" ? "Record" : nil }
        field.beginRecording()
        field.keyDown(with: try key(49, .control, chars: " "))  // ⌃ Space
        #expect(field.isWaitingForKeys && landed.isEmpty)
        field.keyDown(with: try key(9, [.control, .shift], chars: "v"))  // ⌃ ⇧ V
        #expect(!field.isWaitingForKeys && landed == ["control+shift+v"])
    }

    /// A cancel field records Escape on its own; any other field stops waiting on it.
    @Test func escapeRecordsOnlyForCancel() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        let field = ShortcutRecorder(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView?.addSubview(field)
        var landed: [String?] = []
        field.onChange = { landed.append($0) }
        field.beginRecording()
        field.keyDown(with: try key(53))
        #expect(!field.isWaitingForKeys && landed.isEmpty)
        field.forCancel = true
        field.beginRecording()
        field.keyDown(with: try key(53))
        #expect(landed == ["escape"])
    }
}
