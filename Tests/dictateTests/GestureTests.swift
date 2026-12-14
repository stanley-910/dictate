import CoreGraphics
import Foundation
import Testing
@testable import dictate

/// Replays Control events: (side, down, seconds). `nil` side: any other
/// input (a key, a click, another modifier). Returns the event indexes
/// that fired.
private func replay(_ events: [(ControlTaps.Side?, Bool, Double)], alone: Bool = true, takes: [Int]? = nil) -> [Int] {
    var taps = ControlTaps()
    var fired: [Int] = []
    for (i, (side, down, t)) in events.enumerated() {
        guard let side else { taps.reset(); continue }
        if taps.control(side, isDown: down, alone: alone, at: t, take: takes?[i] ?? 1) { fired.append(i) }
    }
    return fired
}

struct ControlTapTests {
    @Test func twoCleanTapsOfEitherSideCancel() {
        for side in [ControlTaps.Side.left, .right] {
            #expect(replay([(side, true, 0), (side, false, 0.08), (side, true, 0.2), (side, false, 0.28)]) == [3])
        }
    }

    @Test func aHeldControlIsNotATap() {
        // The first held too long, then the second.
        #expect(replay([(.left, true, 0), (.left, false, 0.3), (.left, true, 0.4), (.left, false, 0.45)]).isEmpty)
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (.left, true, 0.2), (.left, false, 0.5)]).isEmpty)
    }

    @Test func tapsTooFarApartOrBouncingDoNotPair() {
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (.left, true, 0.5), (.left, false, 0.6)]).isEmpty)
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (.left, true, 0.11), (.left, false, 0.2)]).isEmpty)
    }

    @Test func aLateSecondTapCanStartANewPair() {
        let events: [(ControlTaps.Side?, Bool, Double)] = [
            (.left, true, 0), (.left, false, 0.1),      // alone
            (.left, true, 1.0), (.left, false, 1.1),    // too late to pair: a new first tap
            (.left, true, 1.25), (.left, false, 1.3),   // pairs with it
        ]
        #expect(replay(events) == [5])
    }

    @Test func mixedSidesDoNotPair() {
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (.right, true, 0.2), (.right, false, 0.3)]).isEmpty)
    }

    @Test func otherModifiersHeldDoNotCount() {
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (.left, true, 0.2), (.left, false, 0.3)], alone: false).isEmpty)
    }

    @Test func anyKeyOrClickInBetweenBreaksIt() {
        // Control+Space (the stop key) then a tap: the space breaks the first.
        #expect(replay([(.left, true, 0), (nil, true, 0.05), (.left, false, 0.1), (.left, true, 0.2), (.left, false, 0.3)]).isEmpty)
        // A key between the taps.
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (nil, true, 0.15), (.left, true, 0.2), (.left, false, 0.3)]).isEmpty)
        // A key during the second press: Control+C is a shortcut.
        #expect(replay([(.left, true, 0), (.left, false, 0.1), (.left, true, 0.2), (nil, true, 0.25), (.left, false, 0.3)]).isEmpty)
    }

    @Test func tapsNeverSpanTwoRecordings() {
        let events: [(ControlTaps.Side?, Bool, Double)] = [(.left, true, 0), (.left, false, 0.1), (.left, true, 0.2), (.left, false, 0.3)]
        #expect(replay(events, takes: [1, 1, 2, 2]).isEmpty)
        #expect(replay(events, takes: [2, 2, 2, 2]) == [3])
    }

    @Test func aTripleTapCancelsOnceAndStartsOver() {
        var events: [(ControlTaps.Side?, Bool, Double)] = []
        for k in 0..<4 { events += [(.left, true, Double(k) * 0.2), (.left, false, Double(k) * 0.2 + 0.08)] }
        #expect(replay(events) == [3, 7])
    }

    @Test func aReleaseWithoutItsPressIsIgnored() {
        #expect(replay([(.left, false, 0), (.left, true, 0.1), (.left, false, 0.15), (.left, true, 0.3), (.left, false, 0.35)]) == [4])
    }

    @Test func readsSidesAndWhetherControlIsAlone() {
        let ctrl = CGEventFlags.maskControl.rawValue
        func flags(_ raw: UInt64) -> CGEventFlags { CGEventFlags(rawValue: raw) }
        let leftDown = ControlTaps.read(keyCode: 59, flags: flags(ctrl | ControlTaps.leftBit))
        #expect(leftDown?.side == .left && leftDown?.isDown == true && leftDown?.alone == true)
        let leftUp = ControlTaps.read(keyCode: 59, flags: flags(0x100))
        #expect(leftUp?.isDown == false && leftUp?.alone == true)
        // Right pressed while left is down: both held, not alone.
        let both = ControlTaps.read(keyCode: 62, flags: flags(ctrl | ControlTaps.leftBit | ControlTaps.rightBit))
        #expect(both?.side == .right && both?.isDown == true && both?.alone == false)
        // Left let go while right is still down.
        let oneLeft = ControlTaps.read(keyCode: 59, flags: flags(ctrl | ControlTaps.rightBit))
        #expect(oneLeft?.isDown == false && oneLeft?.alone == false)
        // Shift held with it.
        let shift = ControlTaps.read(keyCode: 59, flags: flags(ctrl | ControlTaps.leftBit | CGEventFlags.maskShift.rawValue))
        #expect(shift?.alone == false)
        #expect(ControlTaps.read(keyCode: 56, flags: flags(CGEventFlags.maskShift.rawValue)) == nil)
    }

    @Test func aLoneControlHotkeyTurnsTheGestureOff() {
        var c = Config()
        #expect(DictateApp.controlTapsAllowed(c, hotkeys: [Hotkey.parse("control+space")!]))
        #expect(!DictateApp.controlTapsAllowed(c, hotkeys: [Hotkey.parse("control+space")!, Hotkey.parse("right_control")!]))
        #expect(DictateApp.controlTapsAllowed(c, hotkeys: [Hotkey.parse("fn")!]))
        c.doubleTapControlCancels = false
        #expect(!DictateApp.controlTapsAllowed(c, hotkeys: [Hotkey.parse("control+space")!]))
    }

    /// Plays hotkey events through `Trigger` as the app does and returns,
    /// after each, whether Control taps may cancel the take.
    private func armedAfter(_ events: [(Trigger.Event, held: Double)], key: Trigger.Key, heardSpeech: Bool = true) -> [Bool] {
        var recording = false, pressStarted = false, armed = false
        return events.map { event, held in
            var s = Trigger.State(recording: recording, ownsRecording: true, heldSeconds: held, pressStarted: pressStarted)
            if case .release = event, recording, pressStarted { s.heardSpeech = heardSpeech }
            let action = Trigger.action(event, key: key, state: s)
            switch action {
            case .start: recording = true; pressStarted = event == .press; armed = false
            case .stop, .discard: recording = false; armed = false
            case .none: break
            }
            if recording, ControlTaps.arms(after: event, key: key, state: s, action: action) { armed = true }
            return armed
        }
    }

    @Test func onlyAToggleTakeWithItsKeyLetGoArms() {
        let toggle = Trigger.Key(mode: .toggle, holdAfterSeconds: 0.4)
        // Tapped: not while the key is down, armed once it is let go, off when stopped.
        #expect(armedAfter([(.press, 0), (.release(clean: true), 0.1), (.press, 0), (.release(clean: true), 0.1)], key: toggle)
                == [false, true, false, false])
        // Held to talk: never armed, letting go stops.
        #expect(armedAfter([(.press, 0), (.release(clean: true), 0.8)], key: toggle) == [false, false])
        // A slow press with nothing said became a toggle: armed.
        #expect(armedAfter([(.press, 0), (.release(clean: true), 1.0)], key: toggle, heardSpeech: false) == [false, true])
        // Held past the silent limit: push-to-talk after all.
        #expect(armedAfter([(.press, 0), (.release(clean: true), 2.5)], key: toggle, heardSpeech: false) == [false, false])
        // A lone toggle key starts on its release: armed then.
        let lone = Trigger.Key(mode: .toggle, lone: true, holdAfterSeconds: 0.4)
        #expect(armedAfter([(.press, 0), (.release(clean: true), 0.1), (.press, 0), (.release(clean: true), 0.1)], key: lone)
                == [false, true, true, false])
        // Hold mode and a holdHotkey: push-to-talk, never armed.
        let hold = Trigger.Key(mode: .hold)
        #expect(armedAfter([(.press, 0)], key: hold) == [false])
        #expect(armedAfter([(.press, 0), (.release(clean: true), 3)], key: hold) == [false, false])
        #expect(armedAfter([(.press, 0), (.release(clean: true), 0.1)], key: Trigger.Key(mode: .hold, lone: true)) == [false, false])
    }

    @Test func aLateDoubleTapCannotCancelALaterTake() {
        let gate = ControlTapGate()
        #expect(gate.armed == nil && !gate.claim(1))
        gate.arm(1)
        #expect(gate.armed == 1)
        // Take 1 ended and take 2 armed before take 1's double tap reached main.
        gate.disarm()
        gate.arm(2)
        #expect(!gate.claim(1) && gate.armed == 2)
        #expect(gate.claim(2) && gate.armed == nil && !gate.claim(2))
        // Take 3 still holding its key: not armed, so a stray tap does nothing.
        #expect(!gate.claim(3))
    }

    @Test func configDefaultsAndOptOut() throws {
        let d = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(d.doubleTapControlCancels && d.ownModifierGraceSeconds == 0.4 && d.pasteLastHotkey == nil)
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"doubleTapControlCancels": false, "ownModifierGraceSeconds": 0.25, "pasteLastHotkey": "control+option+v"}"#.utf8))
        #expect(!c.doubleTapControlCancels && c.ownModifierGraceSeconds == 0.25 && c.pasteLastHotkey == "control+option+v")
    }
}
