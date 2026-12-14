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

    @Test func configDefaultsAndOptOut() throws {
        let d = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(d.doubleTapControlCancels && d.ownModifierGraceSeconds == 0.4 && d.pasteLastHotkey == nil)
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"doubleTapControlCancels": false, "ownModifierGraceSeconds": 0.25, "pasteLastHotkey": "control+option+v"}"#.utf8))
        #expect(!c.doubleTapControlCancels && c.ownModifierGraceSeconds == 0.25 && c.pasteLastHotkey == "control+option+v")
    }
}
