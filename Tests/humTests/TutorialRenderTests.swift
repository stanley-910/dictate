import AppKit
import SwiftUI
import Testing
@testable import hum

/// Opt-in (`HUM_TUTORIAL_SHOTS`, a folder): each tutorial lesson and the send
/// demo's beats, light and dark, for the design canvas. The pill the app pins
/// over the window's foot is drawn in its place.
@Suite(.serialized) @MainActor struct TutorialRenderTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_TUTORIAL_SHOTS"] != nil))
    func shots() throws {
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["HUM_TUTORIAL_SHOTS"]))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = NSApplication.shared
        typealias E = TutorialModel.Event
        let shots: [(String, TutorialModel.Lesson, [E], PillPreview.State?)] = [
            ("01-toggle-waiting", .toggle, [], nil),
            ("02-toggle-recording", .toggle, [.started], .recording),
            ("03-toggle-done", .toggle, [.started, .stopped(held: false), .pasted("Remind me to call the bank tomorrow morning.")], .pasted),
            ("04-hold-waiting", .hold, [], nil),
            ("05-hold-recording", .hold, [.started], .recording),
            ("06-send-waiting", .send, [], nil),
            ("07-send-recording", .send, [.started], .recording),
            ("08-send-missed", .send, [.started, .stopped(held: false), .pasted("Add the setup window to the README.")], nil),
            ("09-send-holding", .send, [.started, .stopped(held: false)], .send),
            ("10-rewind-recording", .rewind, [.started], .recording),
            ("11-rewind-done", .rewind, [.started, .rewound, .stopped(held: false), .pasted("Let's ship the setup window today.")], .pasted),
        ]
        for (name, lesson, events, pinned) in shots {
            for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let model = TutorialModel(lesson: lesson)
                events.forEach(model.handle)
                let root = TutorialView(model: model, look: PillLook(), pinned: pinned)
                    .frame(width: SetupView.size.width, height: SetupView.size.height)
                    .background(HumThemeBackground())
                    .ignoresSafeArea()
                let w = NSWindow(contentViewController: NSHostingController(rootView: root))
                w.styleMask = [.titled, .closable, .fullSizeContentView]
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.appearance = NSAppearance(named: appearance)
                w.setContentSize(SetupView.size)
                w.orderFront(nil)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
                let view = try #require(w.contentView?.superview)
                w.displayIfNeeded()
                let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("\(name)-\(look).png"))
                w.close()
            }
        }
    }
}

/// The window's own grey, for renders outside SetupView.
private struct HumThemeBackground: View {
    @Environment(\.humTheme) private var theme
    var body: some View { theme.window }
}
