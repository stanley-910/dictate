import AppKit
import Foundation
import Testing
@testable import hum

@MainActor struct TutorialTests {
    typealias E = TutorialModel.Event

    /// Waits for `done`, up to 10 s: the main queue runs late while the whole suite does.
    private func until(_ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !done() && Date() < end { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func pressToTalkLandsAndMovesOn() async throws {
        let t = TutorialModel(lesson: .toggle)
        t.handle(.started)
        #expect(t.phase == .recording)
        t.handle(.stopped(held: false))
        #expect(t.phase == .transcribing)
        t.handle(.pasted("  Hello there. "))
        #expect(t.phase == .done && t.typed == "Hello there.")
        try await until { t.lesson == .hold }
        #expect(t.lesson == .hold && t.phase == .waiting && t.typed.isEmpty)
    }

    @Test func holdLessonWantsAHeldTake() {
        let t = TutorialModel(lesson: .hold)
        [E.started, .stopped(held: false), .pasted("Toggled.")].forEach(t.handle)
        #expect(t.phase == .waiting && t.lesson == .hold)
        [E.started, .stopped(held: true), .pasted("Held.")].forEach(t.handle)
        #expect(t.phase == .done)
    }

    @Test func nothingHeardOrCancelledGoesBackToWaiting() {
        let t = TutorialModel(lesson: .toggle)
        [E.started, .stopped(held: false), .pasted("")].forEach(t.handle)
        #expect(t.phase == .waiting)
        [E.started, .cancelled].forEach(t.handle)
        #expect(t.phase == .waiting)
    }

    @Test func rewindLessonFinishesOnlyAfterARewind() {
        let t = TutorialModel(lesson: .rewind)
        [E.started, .stopped(held: false), .pasted("No slip.")].forEach(t.handle)
        #expect(t.phase == .waiting && t.sent == ["No slip."])
        [E.started, .rewound, .stopped(held: false), .pasted("Fixed it.")].forEach(t.handle)
        #expect(t.phase == .done && t.sent.last == "Fixed it.")
        // It waits for Start Dictating: no more takes count.
        [E.started].forEach(t.handle)
        #expect(t.phase == .done)
    }

    @Test func sendLessonWantsControlHeld() async throws {
        let t = TutorialModel(lesson: .send)
        // Long enough that moving on can't overtake the check, however slow the run.
        t.praiseHold = 60
        #expect(t.live)
        [E.started, .stopped(held: false), .pasted("Pasted only.")].forEach(t.handle)
        #expect(t.phase == .waiting && t.missedSend && t.bar == "Pasted only." && t.sent.isEmpty)
        [E.started, .stopped(held: false), .sent("Ship it.")].forEach(t.handle)
        #expect(t.bar == "Ship it." && !t.missedSend)
        try await until { t.phase == .done }
        #expect(t.phase == .done && t.sent == ["Ship it."] && t.bar.isEmpty)
    }

    @Test func nextRunsToTheEndAndFinishes() {
        let t = TutorialModel(lesson: .send)
        var finished = 0
        t.finish = { finished += 1 }
        t.next()
        #expect(t.lesson == .rewind && finished == 0)
        t.next()
        #expect(finished == 1)
    }

    /// The send lesson names the key that sends, and is skipped when none does.
    @Test func sendLessonFollowsTheSendKey() {
        let option = TutorialModel(lesson: .send, sendKey: "⌥")
        option.handle(.started)
        #expect(option.line.contains("keep holding ⌥"))
        let none = TutorialModel(lesson: .hold, sendKey: nil)
        #expect(none.lessons == [.toggle, .hold, .rewind])
        none.next()
        #expect(none.lesson == .rewind)
        var c = Config()
        #expect(c.sendKeycap == "⌃")
        c.modifiers = ["shift": .copy]
        #expect(c.sendKeycap == nil)
    }

    /// The keys light as they are: modifiers from the keyboard, the key from the shortcut.
    @Test func keysLightAsPressed() {
        #expect(TutorialKeys.isDown("⌃", flags: .control, keyDown: false))
        #expect(!TutorialKeys.isDown("⌃", flags: [], keyDown: true))
        #expect(TutorialKeys.isDown("Space", flags: [], keyDown: true))
        #expect(!TutorialKeys.isDown("Space", flags: .control, keyDown: false))
    }

    @Test func offPillIsTheLivePillsSize() {
        // The still pill sits exactly under the live one: its resting width, its height.
        #expect(OffPillView.size == NSSize(width: PillWidth.saved, height: PillStyle.size.height))
    }
}
