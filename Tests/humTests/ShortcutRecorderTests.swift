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
}
