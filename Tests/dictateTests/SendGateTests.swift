import CoreGraphics
import Foundation
import Testing
@testable import dictate

struct SendGateTests {
    /// Stop at 0 with the default grace: the grace ends at 0.4.
    private func gate(grace: Double = 0.4) -> SendGate { SendGate(stoppedAt: 0, grace: grace) }

    @Test func heldThroughTheGraceSendsAtItsEnd() {
        var g = gate()
        #expect(g.step(now: 0.1, held: true) == .wait(until: nil))
        g.pasted(at: 0.15)
        #expect(g.step(now: 0.15, held: true) == .wait(until: 0.4))
        #expect(g.step(now: 0.4, held: true) == .send)
    }

    @Test func returnNeverComesSoonerThanAfterThePaste() {
        var g = gate()
        g.pasted(at: 0.35)
        #expect(g.step(now: 0.4, held: true) == .wait(until: 0.35 + SendGate.returnDelay))
        #expect(g.step(now: 0.47, held: true) == .send)
        // Pasted after the grace (it waited on the model's paste): still 120 ms.
        var late = gate()
        #expect(late.step(now: 0.5, held: true) == .wait(until: nil))
        late.pasted(at: 0.55)
        #expect(late.step(now: 0.6, held: true) == .wait(until: 0.55 + SendGate.returnDelay))
    }

    @Test func lettingGoInsideTheGraceSettlesAPasteAtOnce() {
        var g = gate()
        g.pasted(at: 0.1)
        #expect(g.step(now: 0.2, held: false) == .paste(.released))
        // And stays so, held again or not.
        #expect(g.step(now: 0.5, held: true) == .paste(.released))
    }

    @Test func aReleaseHandledLateStillCounts() {
        var g = gate()
        g.pasted(at: 0.1)
        // Let go at 0.3; main gets to it at 0.45, after the grace.
        g.released(at: 0.3)
        #expect(g.step(now: 0.45, held: false) == .paste(.released))
    }

    @Test func lettingGoAfterTheGraceKeepsTheSend() {
        var g = gate()
        g.pasted(at: 0.1)
        g.released(at: 0.42)
        #expect(g.step(now: 0.43, held: false) == .send)
    }

    @Test func typingANewRecordingOrAnotherAppWithdrawsIt() {
        for why in [SendGate.Withdrawn.input, .recording, .focus] {
            var g = gate()
            g.pasted(at: 0.1)
            g.withdraw(why)
            #expect(g.step(now: 0.5, held: true) == .paste(why))
            g.withdraw(.released)
            #expect(g.step(now: 0.6, held: true) == .paste(why))
        }
    }

    @Test func theFirstPasteTimeSticks() {
        var g = gate()
        g.pasted(at: 0.1)
        g.pasted(at: 0.3)
        #expect(g.pastedAt == 0.1)
    }

    @Test func aZeroGraceSendsAfterThePaste() {
        var g = gate(grace: 0)
        g.pasted(at: 0.05)
        #expect(g.step(now: 0.06, held: true) == .wait(until: 0.05 + SendGate.returnDelay))
        #expect(g.step(now: 0.2, held: true) == .send)
    }

    @Test func onlyAPasteOrSendChoiceIsPastedEarly() {
        #expect(SendGate.decides(without: .paste, with: .send))
        #expect(!SendGate.decides(without: .paste, with: .paste))
        #expect(!SendGate.decides(without: .copy, with: .send))
        #expect(!SendGate.decides(without: .send, with: .send))
        #expect(!SendGate.decides(without: .paste, with: .copy))
    }

    @Test func pastesEarlyOnlyWhenNothingElseCouldHappen() {
        func early(text: String = "Hello there.", recording: Bool = false, idle: Bool = true, stopped: pid_t? = 7, front: pid_t? = 7,
                   without: Config.Delivery = .paste, with: Config.Delivery = .send) -> Bool {
            SendGate.canPasteEarly(text: text, recording: recording, pasterIdle: idle, stoppedIn: stopped, frontNow: front,
                                   without: without, with: with)
        }
        #expect(early())
        #expect(!early(text: ""))
        #expect(!early(text: "Here it is: \(ClipboardHistory.placeholder)"))
        #expect(!early(recording: true))
        #expect(!early(idle: false))
        #expect(!early(front: 8))
        #expect(!early(stopped: nil))
        #expect(!early(without: .copy))
    }

    /// The config the user has: control+space, control sends. Shift held
    /// makes a copy, so then nothing is pasted early.
    @Test func controlSendConfigChoices() {
        var c = Config()
        c.modifiers = ["shift": .copy, "control": .send]
        let own = CGEventFlags.maskControl
        #expect(SendGate.decides(without: c.delivery(for: []), with: c.delivery(for: own)))
        #expect(!SendGate.decides(without: c.delivery(for: .maskShift), with: c.delivery(for: own.union(.maskShift))))
    }

    @Test func graceIsConfigurable() {
        #expect(HeldModifiers.wait(own: .maskControl, now: .maskControl, sinceStop: 0.1, grace: 0.25) == 0.15)
        #expect(HeldModifiers.wait(own: .maskControl, now: .maskControl, sinceStop: 0.3, grace: 0.25) == nil)
        #expect(HeldModifiers.wait(own: .maskControl, now: .maskControl, sinceStop: 0, grace: 0) == nil)
    }

    /// A whole run on a clock: decode lands at 0.18 s with Control down,
    /// the paste goes at once, and the Return at the grace's end, not
    /// before; let go at 0.3 instead and no Return ever goes.
    @Test func timelines() {
        func run(releaseAt: Double?, typedAt: Double? = nil) -> (returnAt: Double?, outcome: SendGate.Step) {
            var g = gate()
            g.pasted(at: 0.18)
            var t = 0.18
            while t < 2 {
                if let typedAt, t >= typedAt { g.withdraw(.input) }
                let held = releaseAt.map { t < $0 } ?? true
                if let releaseAt, t >= releaseAt { g.released(at: releaseAt) }
                let step = g.step(now: t, held: held)
                switch step {
                case .send: return (t, step)
                case .paste: return (nil, step)
                case .wait: t += 0.01
                }
            }
            return (nil, .wait(until: nil))
        }
        let held = run(releaseAt: nil)
        #expect(held.outcome == .send && abs(held.returnAt! - 0.4) < 0.011)
        #expect(run(releaseAt: 0.3).outcome == .paste(.released))
        #expect(run(releaseAt: 0.41).outcome == .send)
        #expect(run(releaseAt: nil, typedAt: 0.25).outcome == .paste(.input))
    }
}
