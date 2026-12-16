import AppKit
import SwiftUI
import Testing
@testable import hum

/// Opt-in (`HUM_SETTINGS_SHOTS`, a folder): each Settings page as it draws
/// with a default config, light and dark, as PNGs for the design canvas.
@Suite(.serialized) @MainActor struct SettingsRenderTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_SETTINGS_SHOTS"] != nil))
    func shots() throws {
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["HUM_SETTINGS_SHOTS"]))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hum-settings-\(UUID().uuidString).json")
        // An empty recordings folder: the shots go on the design canvas, so
        // they must never show the user's own recordings or history.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hum-shots-\(UUID().uuidString)")
        Recovery.directoryOverride = dir
        defer {
            Recovery.directoryOverride = nil
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: dir)
        }
        try FileManager.default.createDirectory(at: Recovery.recordings, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for page in SettingsModel.Page.allCases {
            for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let model = SettingsModel(page: page, file: file)
                let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
                w.styleMask = [.titled, .fullSizeContentView]
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.appearance = NSAppearance(named: look)
                w.setContentSize(NSSize(width: 820, height: 620))
                w.orderFront(nil)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                try snap(w, to: out.appendingPathComponent("\(page.rawValue)-\(name).png"))
                w.close()
            }
        }
    }

    /// The shortcut field set, waiting, with ⌃ ⇧ held, and refusing a taken key.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_SETTINGS_SHOTS"] != nil))
    func recorderStates() throws {
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["HUM_SETTINGS_SHOTS"]))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            // One window each: a field waiting for keys holds the focus.
            let states: [(String, (ShortcutRecorder) throws -> Void)] = [
                ("set", { $0.spec = "control+space" }),
                ("waiting", { $0.beginRecording() }),
                ("holding", { f in
                    f.beginRecording()
                    f.flagsChanged(with: try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [.control, .shift],
                        timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)))
                }),
                ("taken", { f in
                    f.isTaken = { _ in "Paste last transcript" }
                    f.beginRecording()
                    f.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control], timestamp: 0,
                        windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
                }),
            ]
            for (state, setUp) in states {
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 44), styleMask: [.borderless], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.appearance = NSAppearance(named: look)
                let f = ShortcutRecorder(frame: NSRect(x: 20, y: 10, width: 220, height: 24))
                try #require(w.contentView).addSubview(f)
                w.orderFront(nil)
                try setUp(f)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
                try snap(w, to: out.appendingPathComponent("recorder-\(state)-\(name).png"))
                w.close()
            }
        }
    }

    private func snap(_ window: NSWindow, to url: URL) throws {
        let view = try #require(window.contentView?.superview)
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}
