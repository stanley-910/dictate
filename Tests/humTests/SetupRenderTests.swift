import AppKit
import SwiftUI
import Testing
@testable import hum

/// Opt-in (`HUM_SETUP_SHOTS`, a folder): each setup step, light and dark, as
/// PNGs for the design canvas. Permissions are faked; nothing is asked.
@Suite(.serialized) @MainActor struct SetupRenderTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_SETUP_SHOTS"] != nil))
    func shots() throws {
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["HUM_SETUP_SHOTS"]))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hum-setup-\(UUID().uuidString).json")
        try Data(#"{"keepRecordings": 1, "history": false}"#.utf8).write(to: file)
        let real = Permission.check
        defer { Permission.check = real; try? FileManager.default.removeItem(at: file) }
        _ = NSApplication.shared

        typealias States = [Permission: Permission.State]
        let shots: [(String, SetupModel.Step, States, Set<Permission>)] = [
            ("1-welcome", .welcome, [:], []),
            ("2-permissions", .permissions, [:], []),
            ("3-permissions-sent", .permissions, [.microphone: .allowed], [.accessibility]),
            ("4-permissions-allowed", .permissions, [.microphone: .allowed, .accessibility: .allowed], []),
            ("5-mic-denied", .permissions, [.microphone: .denied], []),
            ("6-privacy", .privacy, [:], []),
            ("7-done", .done, [:], []),
        ]
        for (name, step, states, sent) in shots {
            Permission.check = { states[$0] ?? .notAsked }
            for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let model = SetupModel(step: step, settings: SettingsModel(file: file))
                model.sent = sent
                let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
                w.styleMask = [.titled, .closable, .fullSizeContentView]
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.appearance = NSAppearance(named: appearance)
                w.setContentSize(SetupView.size)
                w.orderFront(nil)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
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
