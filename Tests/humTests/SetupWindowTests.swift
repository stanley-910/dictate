import Foundation
import Testing
@testable import hum

/// The first-run window's steps, with the permissions faked.
@Suite(.serialized) @MainActor struct SetupWindowTests {
    static func model(_ states: [Permission: Permission.State], at step: SetupModel.Step = .permissions) -> SetupModel {
        Permission.check = { states[$0] ?? .notAsked }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hum-setup-\(UUID().uuidString).json")
        return SetupModel(step: step, settings: SettingsModel(file: file))
    }

    /// Continue waits for the two needed; Screen Recording is never required.
    @Test func continueWaitsForMicrophoneAndAccessibility() {
        let real = Permission.check
        defer { Permission.check = real }
        #expect(!Self.model([:]).requiredAllowed)
        #expect(!Self.model([.microphone: .allowed]).requiredAllowed)
        #expect(!Self.model([.microphone: .denied, .accessibility: .allowed]).requiredAllowed)
        #expect(Self.model([.microphone: .allowed, .accessibility: .allowed]).requiredAllowed)
        #expect(!Permission.screenRecording.required)
    }

    /// A switch flipped in System Settings shows at the next look.
    @Test func refreshPicksUpAGrant() {
        let real = Permission.check
        defer { Permission.check = real }
        let m = Self.model([:])
        #expect(m.state(.accessibility) == .notAsked)
        Permission.check = { _ in .allowed }
        m.refresh()
        #expect(m.state(.accessibility) == .allowed && m.requiredAllowed)
    }

    /// Each step reached is reported (Hum keeps it, to reopen there), and Done finishes.
    @Test func stepsAreReportedAndDoneFinishes() {
        let real = Permission.check
        defer { Permission.check = real }
        let m = Self.model([:], at: .welcome)
        var reached: [SetupModel.Step] = [], finished = false
        m.reached = { reached.append($0) }
        m.finish = { finished = true }
        for _ in 0..<3 { m.next() }
        #expect(reached == [.permissions, .privacy, .done] && !finished)
        m.back()
        #expect(m.step == .privacy && reached.count == 3)
        m.next(); m.next()
        #expect(finished)
    }

    /// Every pane link goes to its own Privacy list.
    @Test func panesOpenTheirLists() {
        #expect(Permission.microphone.pane.absoluteString.hasSuffix("Privacy_Microphone"))
        #expect(Permission.accessibility.pane.absoluteString.hasSuffix("Privacy_Accessibility"))
        #expect(Permission.screenRecording.pane.absoluteString.hasSuffix("Privacy_ScreenCapture"))
    }

    /// Done's Gaz flies on the recording bird's slow stroke and bobs, without tilting, and holds
    /// still at rest under Reduce Motion.
    @Test func flyingGazMovesUnlessReduceMotion() {
        let rest = FlyingGaz.pose(at: 0.3, still: true)
        #expect(rest.frame == MenuBarIcon.Frame() && rest.bob == 0)
        let times = stride(from: 0.0, to: 2.4, by: 1 / FlyingGaz.fps)
        let poses = Set(times.map { FlyingGaz.pose(at: $0, still: false).frame })
        #expect(poses.count >= 4)
        let bobs = times.map { FlyingGaz.pose(at: $0, still: false).bob }
        #expect(bobs.max()! - bobs.min()! > 1 && bobs.max()! - bobs.min()! < 3.5)
        // One stroke a little over a second: the slow beat of a quiet take.
        #expect(abs(1 / FlyingGaz.beatHz - 1.18) < 0.01)
    }
}
