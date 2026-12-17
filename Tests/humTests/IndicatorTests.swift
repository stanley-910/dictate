import Foundation
import Testing
@testable import hum

/// When the pill redraws and what it says (`PillClock`).
struct IndicatorTests {
    typealias Tick = PillClock.Tick

    @Test(arguments: [
        // A recording's timer ticks on the second while the waveform is still;
        // the other recording-like modes tick only while it moves.
        (Indicator.Mode.recording, 0.0, true, nil, Tick.frames),
        (.recording, 5.3, false, nil, .countdown(first: 0.7 + 0.01)),
        (.armed, 0, true, nil, .frames),
        (.armed, 0, false, nil, .idle),
        (.micIssue, 0, false, nil, .idle),
        (.micIssue, 0, true, nil, .frames),
        // Near the stop: frames while it moves, else once a second on the turn.
        (.ending, 0, true, 29.4, .frames),
        (.ending, 0, false, 29.4, .countdown(first: 0.4 + 0.01)),
        (.ending, 0, false, 30, .countdown(first: 1.01)),
        (.ending, 0, false, nil, .idle),
        (.ending, 0, false, 0, .idle),
        // A decode moves from its first frame.
        (.transcribing, 0, false, nil, .frames),
        (.transcribing, 2, false, nil, .frames),
        // No speech flattens what was drawn, then stops.
        (.nothing, 0, true, nil, .frames),
        (.nothing, 0.5, false, nil, .idle),
        // A pending send sweeps; a copy is static.
        (.sendArmed, 0, true, nil, .frames),
        (.copied, 0, true, nil, .idle),
    ] as [(Indicator.Mode, TimeInterval, Bool, TimeInterval?, Tick)])
    func tick(_ mode: Indicator.Mode, _ elapsed: TimeInterval, _ moving: Bool, _ remaining: TimeInterval?, _ want: Tick) {
        let got = PillClock.tick(mode, elapsed: elapsed, moving: moving, remaining: remaining)
        switch (got, want) {
        case (.countdown(let a), .countdown(let b)):
            #expect(abs(a - b) < 1e-9)
        default:
            #expect(got == want)
        }
    }

    @Test func thresholds() {
        #expect(PillClock.frame == 1.0 / 30)
    }

    @Test(arguments: [
        (29.4, "0:30"), (29.0, "0:29"), (30, "0:30"), (0.2, "0:01"), (0, "0:00"), (-3, "0:00"),
        (60, "1:00"), (59.5, "1:00"), (125, "2:05"),
    ])
    func countdown(_ remaining: TimeInterval, _ shown: String) {
        #expect(PillClock.countdown(remaining) == shown)
    }

    @Test(arguments: [
        // A recording shows its time so far, in whole seconds.
        (Indicator.Mode.recording, 0.0, nil, nil, "0:00"),
        (.recording, 14.9, nil, nil, "0:14"),
        (.recording, 75, nil, nil, "1:15"),
        (.armed, 0, nil, nil, "⎋"),
        (.ending, 0, 29.4, nil, "0:30"),
        (.ending, 0, nil, nil, nil),
        (.micIssue, 0, nil, nil, "No input"),
        (.micIssue, 0, nil, "Switching mic", "Switching mic"),
        // A decode counts from the stop in hundredths: most are under a second.
        (.transcribing, 0, nil, nil, "0.00s"),
        (.transcribing, 0.256, nil, nil, "0.26s"),
        (.transcribing, 2.7, nil, nil, "2.70s"),
        (.nothing, 0, nil, nil, "Too quiet"),
        (.sendArmed, 0.42, nil, nil, "0.42s"),
        (.copied, 0, nil, nil, "Copied"),
        // The note is for a mic issue only.
        (.recording, 0, nil, "Switching mic", "0:00"),
    ] as [(Indicator.Mode, TimeInterval, TimeInterval?, String?, String?)])
    func label(_ mode: Indicator.Mode, _ elapsed: TimeInterval, _ remaining: TimeInterval?, _ note: String?, _ text: String?) {
        #expect(PillClock.label(mode, elapsed: elapsed, remaining: remaining, note: note) == text)
    }

    @Test(arguments: [
        (Indicator.Mode.recording, nil, nil, "Recording"),
        (.armed, nil, nil, "Press Escape again to cancel"),
        (.ending, 29.4, nil, "Stops in 0:30"),
        (.ending, nil, nil, "Stopping soon"),
        (.micIssue, nil, "Switching mic", "Switching mic"),
        (.transcribing, nil, nil, "Transcribing"),
        (.sendArmed, nil, nil, "Will send"),
        (.copied, nil, nil, "Copied"),
        (.nothing, nil, nil, "Too quiet"),
    ] as [(Indicator.Mode, TimeInterval?, String?, String)])
    func spoken(_ mode: Indicator.Mode, _ remaining: TimeInterval?, _ note: String?, _ text: String) {
        #expect(PillClock.spoken(mode, elapsed: 0, remaining: remaining, note: note) == text)
    }

    /// The frozen wave dims from the stop.
    @Test(arguments: [(0.0, 1.0), (0.1, 0.65), (0.2, 0.3), (5, 0.3)])
    func dim(_ elapsed: TimeInterval, _ alpha: Double) {
        #expect(abs(Double(PillClock.dim(elapsed)) - alpha) < 1e-6)
    }

}

struct InputNoteTests {
    @Test func namesTheMicItSwitchedTo() {
        #expect(HumApp.inputNote("switched to MacBook Pro Microphone") == "Using MacBook Pro Microphone")
        #expect(HumApp.inputNote("gone") == "Mic gone")
        #expect(HumApp.inputNote("silent") == nil)
    }

    /// The hotkey with no microphone says so, still and tangerine like No input,
    /// and a mic that would not open says that instead.
    @Test func noMicrophoneSaysSo() {
        #expect(HumApp.startFailureNote(HumError.noMicrophone) == nil)
        #expect(HumApp.startFailureNote(HumError.audio("cannot open input (-50)")) == "Mic unavailable")
        #expect(PillClock.label(.noMic, elapsed: 0, remaining: nil, note: nil) == "No microphone")
        #expect(PillClock.label(.noMic, elapsed: 0, remaining: nil, note: "Mic unavailable") == "Mic unavailable")
        #expect(PillClock.spoken(.noMic, elapsed: 0, remaining: nil, note: nil) == "No microphone")
        #expect(PillStyle.tone(.noMic).light == PillStyle.tone(.micIssue).light)
        #expect(PillClock.tick(.noMic, elapsed: 0, moving: false, remaining: nil) == .idle)
        #expect(HumApp.noMicHold >= 1.2)
    }

    /// No speech is a mic problem as far as the user can act on it: the same light as No input.
    @Test func tooQuietLooksLikeNoInput() {
        #expect(PillStyle.tone(.nothing).light == PillStyle.tone(.micIssue).light)
        #expect(PillClock.label(.nothing, elapsed: 0, remaining: nil, note: nil) == "Too quiet")
        // Nothing said at all is not a fault: grey, and says so.
        #expect(PillClock.label(.silent, elapsed: 0, remaining: nil, note: nil) == "No speech")
        #expect(PillStyle.tone(.silent).light == PillStyle.slate)
    }

    /// A paste fills the dimmed wave with the send's green from the left,
    /// holds it at full strength for half a second, then the pill fades.
    @Test func pastedHoldsABeatOfGreen() {
        #expect(PillStyle.tone(.pasted).light == PillStyle.tone(.sendArmed).light)
        #expect(PillClock.label(.pasted, elapsed: 0.42, remaining: nil, note: nil) == "0.42s")
        #expect(PillClock.spoken(.pasted, elapsed: 0, remaining: nil, note: nil) == "Pasted")
        // Green fills in from the left over a beat, then holds still for half a second.
        #expect(PillClock.tick(.pasted, elapsed: 0, moving: false, remaining: nil) == .frames)
        #expect(PillClock.tick(.pasted, elapsed: 0.3, moving: false, remaining: nil) == .idle)
        #expect(Indicator.pastedHold == PillClock.fillIn + 0.5)
        // After a 0.4 s decode, the green still gets its frames from when it landed.
        let landed = Date(), decoded = landed.addingTimeInterval(-0.4)
        for mode in [Indicator.Mode.pasted, .sent] {
            let age = Indicator.animationAge(mode, now: landed.addingTimeInterval(0.01), since: landed,
                                             takeStart: decoded.addingTimeInterval(-5), decodeStart: decoded)
            #expect(PillClock.tick(mode, elapsed: age, moving: false, remaining: nil) == .frames)
        }
        // A second idle while the green holds leaves it be; with nothing holding, the pill goes.
        #expect(!Indicator.hidesAtIdle(outcome: nil, holding: true))
        #expect(Indicator.hidesAtIdle(outcome: nil, holding: false))
        #expect(PillClock.landed(0, elapsed: 0) == 0)
        #expect(PillClock.landed(0.2, elapsed: PillClock.fillIn / 2) > PillClock.landed(0.8, elapsed: PillClock.fillIn / 2))
        #expect((0...1).allSatisfy { PillClock.landed(CGFloat($0), elapsed: PillClock.fillIn) == 1 })
        // The wave itself turns green, not just the light.
        #expect(PillStyle.tone(.pasted).bars != PillStyle.tone(.copied).bars)
    }

    /// A send that went is green at once, as its sweep already filled it, and
    /// lights the border over a beat instead of a second fill.
    @Test func sentLightsTheBorder() {
        #expect(PillStyle.tone(.sent).light == PillStyle.tone(.pasted).light)
        #expect(PillStyle.tone(.sent).bars == PillStyle.tone(.pasted).bars)
        #expect(PillClock.label(.sent, elapsed: 0.61, remaining: nil, note: nil) == "0.61s")
        #expect(PillClock.spoken(.sent, elapsed: 0, remaining: nil, note: nil) == "Sent")
        #expect(PillClock.tick(.sent, elapsed: 0, moving: false, remaining: nil) == .frames)
        #expect(PillClock.tick(.sent, elapsed: PillClock.litIn + 0.1, moving: false, remaining: nil) == .idle)
    }

    /// Room noise alone is silence; soft speech over it is too quiet.
    @Test func silenceIsTellingApartFromQuietSpeech() {
        let rate = Int(Recorder.targetRate)
        func noise(_ seconds: Double, _ rms: Float) -> [Float] {
            (0..<Int(Double(rate) * seconds)).map { i in rms * 1.414 * sin(Float(i) * 0.37) }
        }
        #expect(Dictation.isSilent([Float](repeating: 0, count: rate * 2)))
        #expect(Dictation.isSilent(noise(3, 0.008)))
        // A second of soft speech (0.03) in a room at 0.008.
        #expect(!Dictation.isSilent(noise(1, 0.008) + noise(1, 0.03) + noise(1, 0.008)))
        // One second of it in thirty: time over the room counts, not its share.
        #expect(!Dictation.isSilent(noise(15, 0.008) + noise(1, 0.03) + noise(14, 0.008)))
        // A take too short to know its room: a short word is still sound.
        #expect(!Dictation.isSilent(noise(0.6, 0.03)))
        #expect(Dictation.isSilent(noise(0.6, 0.003)))
        // Soft speech (0.006) in a quiet room (0.0008) is sound, not silence.
        #expect(!Dictation.isSilent(noise(1, 0.0008) + noise(1, 0.006) + noise(1, 0.0008)))
        // A click is not speech.
        #expect(Dictation.isSilent(noise(1.4, 0.008) + noise(0.1, 0.1) + noise(1.5, 0.008)))
    }

    /// A send's clock stops when its text pastes, not when the Return goes.
    @Test func aSendsClockStopsAtItsPaste() {
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        let at = { (s: Double) in t0.addingTimeInterval(s) }
        let shown = { (mode: Indicator.Mode, now: Double, pasted: Double?) in
            PillClock.shown(mode, now: at(now), since: t0, takeStart: t0, decodeStart: t0,
                            decodedIn: mode == .sent ? 0.12 : nil, pastedAt: pasted.map(at))
        }
        #expect(shown(.sendArmed, 0.10, nil) == 0.10)
        #expect(shown(.sendArmed, 0.35, 0.12) == 0.12)
        #expect(shown(.transcribing, 0.35, nil) == 0.35)
        #expect(shown(.sent, 0.60, 0.12) == 0.12)
    }
}
