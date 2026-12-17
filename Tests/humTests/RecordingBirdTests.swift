import AppKit
import Testing
@testable import hum

struct RecordingBirdTests {
    private let rest = BirdFlight.dots(phi: 0, amp: 0, screen: .fine)
    /// The bird as it is drawn: the coarse screen, with the menu bar's beak.
    private let drawn = BirdFlight.dots(phi: 0, amp: 0, screen: RecordingBird.screen)
        + BirdDots.fine.map { BirdFlight.Dot(x: $0.0, y: $0.1, r: $0.2, part: .beak) }

    /// The fine screen keeps the menu bar bird's outline: nothing where the coarse grid has
    /// no dot (the stub that showed off the back), and the beak is the art's own.
    @Test func fineScreenKeepsTheOutline() {
        var inked = Set<Int>()
        for (x, y, _) in BirdDots.coarse { inked.insert(Int(x) * 100 + Int(y)) }
        #expect(BirdArt.density.count == BirdArt.rows && BirdArt.density.allSatisfy { $0.count == BirdArt.cols * 2 })
        #expect(BirdArt.beak.count == BirdArt.rows && BirdArt.beak.allSatisfy { $0.count == BirdArt.cols })
        // At rest every body and wing dot sits under a coarse dot; only the beak is the art's own.
        let stray = rest.filter { $0.x < 27 && $0.r > 0.05 && !inked.contains(Int($0.x) * 100 + Int($0.y)) }
        #expect(stray.isEmpty, "the outline is the menu bar bird's")
        for key in 0..<BirdFlight.keys {
            let dots = BirdFlight.dots(phi: BirdFlight.phases[key], amp: 0.8, screen: .fine)
            let bob = CGFloat(BirdFlight.bob(phi: BirdFlight.phases[key], amp: 0.8))
            // Behind the shoulder, where the coarse grid leaves cell (13, 14) empty.
            let stub = dots.filter { $0.part == .body && Int($0.x) == 13 && Int($0.y - bob) == 14 && $0.r > 0.05 }
            #expect(stub.isEmpty, "key \(key): no body stub off the back")
        }
        let beak = rest.filter { $0.x > 29 }
        #expect(beak.count >= 6, "the art's beak is drawn")
        #expect(beak.map(\.x).max()! > 33, "out to its tip")
        #expect(rest.contains { $0.part == .near } && rest.contains { $0.part == .far })
    }

    /// The flush runs from the core out: the head before the wingtips.
    @Test(arguments: [true, false])
    func flushReachesTheHeadBeforeTheWingtips(_ asDrawn: Bool) {
        let rest = asDrawn ? drawn : self.rest
        func when(_ dots: [BirdFlight.Dot]) -> [Double] { dots.map { BirdMotion.arrival($0, bob: 0) } }
        let head = when(rest.filter { $0.part == .body && $0.x > 22 && $0.y < 10 && $0.x < 27 })
        // The near wing's tip: its dots furthest from the shoulder.
        let near = rest.filter { $0.part == .near }
        let reach = near.map { hypot($0.x - 16.4, $0.y - 10.6) }.max()!
        let tips = when(near.filter { hypot($0.x - 16.4, $0.y - 10.6) > reach - 1.5 })
        let heart = when(rest.filter { hypot($0.x - BirdDots.heart.x, $0.y - BirdDots.heart.y) < 1.5 })
        #expect(heart.max()! < head.min()!, "the heart lights first")
        #expect(head.max()! < tips.min()!, "the head before the wingtips")
    }

    /// Slow enough to see it crawl out unevenly, and through the body in under a second.
    @Test func wavesAreQuick() {
        let rest = drawn
        let latest = rest.map { BirdMotion.arrival($0, bob: 0) }.max()!
        #expect(abs(latest * BirdMotion.flushPace - 0.5) < 0.06, "about half a second to the wingtips")
        let lit = { (age: Double) in rest.filter { BirdMotion.band(arrival: BirdMotion.arrival($0, bob: 0), wave: .init(age: age)) > 0 }.count }
        #expect(lit(0) > 0, "the heart lights at the stop")
        #expect(lit(BirdMotion.flushSeconds) == 0, "and the flush is gone by its end")
    }

    /// One flush as the take stops, none before.
    @Test(arguments: [(nil, []), (0.0, [0.0]), (0.2, [0.2]), (0.9, [0.9]), (1.0, [])] as [(Double?, [Double])])
    func oneFlushAtTheStop(_ stop: Double?, _ ages: [Double]) {
        #expect(BirdMotion.waves(sinceStop: stop).map(\.age) == ages)
    }

    /// The heart grows in: none at first, then from its centre to full.
    /// The heart bursts out once the bird is in: nothing while it fades in, then from
    /// its centre to full in about a tenth of a second.
    @Test func heartGrowsIn() {
        #expect(BirdMotion.heartReveal(0.1) == 0, "not while the bird fades in")
        let first = BirdMotion.openBeat + BirdMotion.firstDot / 2
        #expect(BirdMotion.heartReveal(first) > 0 && BirdMotion.heartReveal(first) < 0.1, "its centre dot alone first")
        #expect(BirdMotion.heartReveal(BirdMotion.openBeat + BirdMotion.firstDot + 0.03) < 0.6)
        #expect(BirdMotion.heartReveal(0.4) == 1)
    }

    /// Its first beat is the strongest: it swells past its size as it bursts out and settles back.
    @Test func firstBeatIsStrong() {
        let peak = BirdMotion.heartGrow(BirdMotion.openBeat + 0.15, level: 0, phi: 1)
        #expect(peak > 1.25)
        #expect(BirdMotion.heartGrow(BirdMotion.openBeat + 0.4, level: 0, phi: 1) < 1.05, "and settles back")
        let later = (0..<100).map { BirdMotion.heartGrow(2, level: 0, phi: Double($0) / 100 * 2 * .pi) }.max()!
        #expect(later < peak, "stronger than the beats after it")
    }

    /// Always in the air: it flaps slowly when you say nothing, and faster as you talk.
    @Test func fliesAndFlapsFasterWithTheVoice() {
        func strokes(_ level: Double) -> Double {
            var d = BirdFlight.Driver(), turns = 0.0, last = 0.0
            for _ in 0..<Int(4 * BirdFlight.fps) {
                d.step(1 / BirdFlight.fps, level: level, mode: .flying)
                if d.phi < last { turns += 1 }
                last = d.phi
            }
            #expect(d.shownAmp > 0.4, "a full flap, quiet or not")
            return turns
        }
        let quiet = strokes(0), loud = strokes(0.8)
        #expect(quiet >= 2, "it flaps while you say nothing")
        #expect(loud > quiet, "and faster as you talk")
    }

    /// Once a wingbeat, while the near wing is off the heart: never under it.
    @Test func heartBeatsWhereItShows() {
        let t = 3.0
        func grow(_ u: Double) -> Double { BirdMotion.heartGrow(t, level: 0, phi: u * 2 * .pi) }
        #expect(grow(BirdMotion.lub) > 1.25, "a clear beat")
        #expect(grow(BirdMotion.dub) > 1.15, "and its echo")
        #expect(grow(0.5) < 1.01, "nothing while the wing is down over it")
        #expect(grow(0.5) == BirdMotion.heartGrow(t, level: 0, phi: 0.3 * 2 * .pi))
        #expect(BirdMotion.heartGrow(t, level: 1, phi: .pi) > grow(0.5), "bigger when you talk")
        // Where it beats, the near wing is not in front of the heart.
        for u in [BirdMotion.lub, BirdMotion.dub] {
            let key = BirdFlight.key(u * 2 * .pi)
            let dots = BirdFlight.dots(phi: BirdFlight.phases[key], amp: 0.6, screen: RecordingBird.screen)
            let near = dots.filter { $0.part == .near && hypot($0.x - BirdDots.heart.x, $0.y - BirdDots.heart.y) < BirdDots.heartRadius }
            #expect(near.isEmpty, "key \(key): the heart is in the open")
        }
    }

    private let home = CGPoint(x: 600, y: 80)
    private let box = RecordingBird.box

    /// Steps `seconds`, returning the furthest it got from home.
    @discardableResult
    private func hover(_ h: inout BirdMotion.Hover, seconds: Double, pointer: CGPoint?, onPill: Bool = false, frame: Double = 1 / 30) -> CGFloat {
        var far: CGFloat = 0, t = 0.0
        while t < seconds {
            h.step(frame, pointer: pointer, onPill: onPill, box: box)
            far = max(far, hypot(h.pos.x - h.home.x, h.pos.y - h.home.y))
            t += frame
        }
        return far
    }

    /// It stays in its spot: with the pointer away it does not move at all.
    @Test func staysInItsSpot() {
        var h = BirdMotion.Hover(home: home)
        #expect(hover(&h, seconds: 5, pointer: CGPoint(x: 0, y: 900)) < 0.01)
        #expect(hover(&h, seconds: 5, pointer: nil) < 0.01)
    }

    /// Near the pointer it leans toward it a little, like aim assist, and back when it goes:
    /// never away from it, never further than a few points, no jumps.
    @Test func leansALittleTowardThePointer() {
        var h = BirdMotion.Hover(home: home)
        let pointer = CGPoint(x: home.x + 70, y: home.y + 15)
        let far = hover(&h, seconds: 2, pointer: pointer)
        #expect(far <= BirdMotion.Hover.most + 0.5, "a few points at most (\(far))")
        #expect(h.pos.x > home.x + 5, "toward the pointer")
        #expect(abs(h.vel.dx) < 200, "no jump")
        hover(&h, seconds: 2, pointer: CGPoint(x: 0, y: 900))
        #expect(hypot(h.pos.x - home.x, h.pos.y - home.y) < 0.5, "and back when it goes")
    }

    /// The pointer moved onto it: it holds still, so it can be tapped or scrolled.
    @Test func holdsStillUnderThePointer() {
        var h = BirdMotion.Hover(home: home)
        hover(&h, seconds: 1 / 30, pointer: CGPoint(x: home.x + 1, y: home.y))
        hover(&h, seconds: 0.5, pointer: CGPoint(x: home.x + 2, y: home.y))
        let at = h.pos
        hover(&h, seconds: 2, pointer: CGPoint(x: home.x + 2, y: home.y))
        #expect(h.holding)
        #expect(hypot(h.pos.x - at.x, h.pos.y - at.y) < 0.5)
        // On the waveform above it counts too.
        hover(&h, seconds: 1, pointer: CGPoint(x: home.x, y: home.y + 200), onPill: true)
        #expect(h.holding)
    }

    /// A pointer already over the waveform as the bird appears does not hold it either.
    @Test func appearingUnderAStillPointerOnTheWaveformDoesNotHold() {
        let p = CGPoint(x: home.x, y: home.y + 60)
        var h = BirdMotion.Hover(home: home, pointer: p)
        hover(&h, seconds: 0.5, pointer: p, onPill: true)
        #expect(!h.holding)
    }

    /// Tapping the bird while still holding a lone push-to-talk modifier: that key is the
    /// hotkey's own, so it does not pick a send.
    @Test(arguments: [("right_control", CGEventFlags.maskControl), ("right_option", .maskAlternate), ("right_command", .maskCommand)])
    func tapStopKeepsTheHoldKeyOwn(_ spec: String, _ flag: CGEventFlags) throws {
        let key = try #require(Hotkey.parse(spec))
        #expect(key.ownFlags(tapped: true).contains(flag))
        #expect(!key.ownFlags(tapped: false).contains(flag), "a key stop is as before")
        let combo = try #require(Hotkey.parse("control+space"))
        #expect(combo.ownFlags(tapped: true) == .maskControl)
    }

    /// Popping up under a pointer that sits still does not hold it there.
    @Test func appearingUnderAStillPointerDoesNotHold() {
        var h = BirdMotion.Hover(home: home, pointer: home)
        hover(&h, seconds: 0.5, pointer: home)
        #expect(!h.holding)
    }

    /// It keeps the way it faces for the take, and tilts only a little.
    @Test func keepsItsFacingAndTiltsALittle() {
        var h = BirdMotion.Hover(home: home)
        h.face = -1
        hover(&h, seconds: 2, pointer: CGPoint(x: home.x + 60, y: home.y))
        #expect(h.face == -1)
        for t in stride(from: 0.0, to: 3, by: 0.1) { #expect(abs(h.tilt(t)) <= 6) }
    }

    /// A swipe moves the cut line along the widened rewind's track, even when it
    /// arrives while the pill is still the bird's short waveform.
    @Test func rewindStartsAtTheEnd() {
        var edit = WaveView.Edit([Float](repeating: 0.1, count: 16_000 * 30), stops: [0], bars: 80)
        edit.scrub(-20, width: Indicator.scrubTrack(resting: Indicator.bareWidth))
        #expect(edit.line > 16_000 * 27, "a small swipe stays near the last words")
        #expect(Indicator.scrubTrack(resting: Indicator.bareWidth) == Indicator.scrubTrack(resting: PillStyle.size.width))
    }

    /// The waveform over the bird spans it, wingtip to a little past the beak.
    @Test func waveformSpansTheBird() {
        let rest = BirdFlight.pose(key: 0, amp: 0)
        let left = rest.map { $0.0 - $0.2 }.min()!, right = rest.map { $0.0 + $0.2 }.max()!
        // From a little behind the far wingtip to a little past the beak.
        let start = RecordingBird.spanMid - RecordingBird.span / 2, end = RecordingBird.spanMid + RecordingBird.span / 2
        #expect(abs(start - (left - RecordingBird.pastWing)) < 0.3, "it starts a little behind the wingtip")
        #expect(abs(end - (right + RecordingBird.pastBeak)) < 0.3, "and ends a little past the beak")
        #expect(abs(Indicator.bareWidth - 2 * PillStyle.rightInset - RecordingBird.span * RecordingBird.unit) < 0.01)
    }

    /// The screen holding most of a window is the one the bird opens on.
    @Test @MainActor func opensOnTheScreenHoldingTheWindow() throws {
        let main = try #require(NSScreen.screens.first)
        let top = main.frame.maxY, f = main.frame
        // A window in the middle of the main screen, in global display coordinates.
        let window = CGRect(x: f.midX - 200, y: top - f.midY - 150, width: 400, height: 300)
        #expect(RecordingBird.screen(holdingMostOf: window) == main)
        #expect(RecordingBird.screen(holdingMostOf: CGRect(x: -100_000, y: -100_000, width: 10, height: 10)) == nil)
    }

    /// Black or white: from the system unless it has looked, then from what is under
    /// it, with slack round the middle so a grey backdrop does not flick it about.
    @Test(arguments: [
        (nil, true, false, true), (nil, false, true, false),
        (0.95, true, true, false), (0.1, false, false, true),
        (0.5, true, true, true), (0.5, false, false, false), (0.55, true, true, true),
    ] as [(Double?, Bool, Bool, Bool)])
    func picksBlackOrWhite(_ luminance: Double?, _ dark: Bool, _ was: Bool, _ white: Bool) {
        #expect(BirdBackdrop.white(luminance: luminance, systemDark: dark, wasWhite: was) == white)
    }

    /// The mean luminance of what it looked at: dark, grey and light in order.
    @Test func readsTheBackdrop() throws {
        func patch(_ grey: Double) throws -> Double {
            let ctx = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(red: grey, green: grey, blue: grey, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let image = try #require(ctx.makeImage())
            return try #require(BirdBackdrop.mean(image))
        }
        let dark = try patch(0), grey = try patch(0.5), light = try patch(1)
        #expect(dark < 0.02 && light > 0.98)
        #expect(dark < grey && grey < light)
    }

    /// The line under the bird and its heart, per the states board: amber ⎋ and heart
    /// for a cancel armed, a violet countdown and heart near the limit, words in the
    /// bird's colour, nothing while it records or decodes.
    @Test(arguments: [
        (Indicator.Mode.recording, nil as String?, false, "coral"),
        (.transcribing, nil, false, "coral"),
        (.sendArmed, nil, false, "coral"),
        (.pasted, nil, false, "coral"),
        (.sent, nil, false, "coral"),
        (.armed, "⎋", true, "amber"),
        (.ending, "0:05", false, "violet"),
        (.micIssue, "No input", false, "coral"),
        (.noMic, "No microphone", false, "coral"),
        (.nothing, "Too quiet", false, "coral"),
        (.silent, "No speech", false, "coral"),
        (.copied, "Copied", false, "coral"),
    ])
    func birdSaysTheState(_ mode: Indicator.Mode, _ text: String?, _ keycap: Bool, _ heart: String) {
        for white in [true, false] {
            let said = Indicator.birdSays(mode, white: white, note: nil, remaining: 4.2)
            #expect(said.note?.text == text)
            #expect((said.note?.keycap ?? false) == keycap)
            let colours = ["coral": PillStyle.coral, "amber": PillStyle.BirdTint.amber.color(white: white),
                           "violet": PillStyle.BirdTint.violet.color(white: white)]
            #expect(said.heart == colours[heart])
            // Words are in the bird's own colour; only amber and violet tint the line.
            if ["amber", "violet"].contains(heart) { #expect(said.note?.color == colours[heart]) } else { #expect(said.note?.color == nil) }
        }
    }

    @Test func noInputSaysTheNote() {
        #expect(Indicator.birdSays(.micIssue, white: true, note: "Switching…", remaining: nil).note?.text == "Switching…")
    }

    /// A decode over the bird is a sine passing along the bars: not frozen (it moves
    /// with time), not greyed (crests reach full alpha), and visible over a quiet end.
    @Test func decodeIsASinePassing() {
        let fs = stride(from: 0.0, through: 1.0, by: 0.05).map { CGFloat($0) }
        func row(_ t: TimeInterval) -> [CGFloat] { fs.map { WaveView.bareShape(0, f: $0, mode: .transcribing, decoding: t, sinking: nil, still: false).level } }
        let a = row(0.3), b = row(0.5)
        #expect(a != b)
        #expect(a.max()! > 0.12)
        let alphas = fs.map { WaveView.bareShape(0.5, f: $0, mode: .transcribing, decoding: 0.3, sinking: nil, still: false).alpha }
        #expect(alphas.max()! > 0.95 && alphas.min()! < 0.5)
        // Recording is drawn as heard.
        #expect(WaveView.bareShape(0.4, f: 0.3, mode: .recording, decoding: 0, sinking: nil, still: false) == (0.4, 1))
        // With Reduce Motion it holds still, a little dim.
        #expect(WaveView.bareShape(0.4, f: 0.3, mode: .transcribing, decoding: 1, sinking: nil, still: true) == (0.4, 0.7))
    }

    @Test func cancelSinksFlat() {
        let half = WaveView.bareShape(0.8, f: 0.5, mode: .recording, decoding: 0, sinking: WaveView.sinkSeconds / 2, still: false).level
        #expect(abs(half - 0.4) < 0.001)
        #expect(WaveView.bareShape(0.8, f: 0.5, mode: .recording, decoding: 0, sinking: WaveView.sinkSeconds, still: false).level == 0)
    }

    /// The state colours read on both backdrops: the pill's own over dark, deeper over light.
    @Test func tintsReadOnTheirBackdrop() {
        for tint in [PillStyle.BirdTint.amber, .violet, .mint] {
            #expect(PillStyle.luminance(tint.color(white: true)) > PillStyle.luminance(tint.color(white: false)))
            // Over white, the deeper one stands out at least 2.5:1 (large, bold marks).
            let l = PillStyle.luminance(tint.color(white: false))
            #expect((1.05) / (l + 0.05) > 2.5)
        }
    }

    /// The bird flies over its waveform, or under it, and flips only where the screen has no room.
    @Test(arguments: [(true, 400.0, false), (true, 30.0, true), (false, 400.0, true), (false, 790.0, false)])
    func waveformSitsOnTheChosenSide(_ birdAbove: Bool, _ y: Double, _ waveOver: Bool) {
        let room = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let resting = NSRect(origin: RecordingBird.windowOrigin(for: CGPoint(x: 500, y: y)), size: BirdView.size)
        let size = NSSize(width: Indicator.bareWidth, height: PillStyle.size.height)
        let o = Indicator.overBird(resting: resting, visible: room, size: size, lift: 0, spanOffset: 0, birdAbove: birdAbove)
        #expect((o.y > CGFloat(y)) == waveOver)
        // Clear of the bird's box either way.
        let box = CGRect(x: 0, y: y - RecordingBird.box.height / 2, width: 1, height: RecordingBird.box.height)
        #expect(waveOver ? o.y >= box.maxY - 1 : o.y + size.height <= box.minY + 1)
        #expect(room.contains(NSRect(origin: o, size: size)))
    }

    /// The time sits behind the bird by its tail, clear of it, on whichever side it faces away from.
    /// Dropped on either half, it faces the open side, without being put away first.
    @Test(arguments: [(100.0, 1.0), (499.0, 1.0), (501.0, -1.0), (900.0, -1.0)])
    func facesTheOpenSide(_ x: Double, _ face: Double) {
        let room = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let got = RecordingBird.face(at: CGPoint(x: x, y: 400), in: room)
        #expect(got == CGFloat(face), "\(got)")
    }

    @Test(arguments: [1.0, -1.0])
    func timeSitsBehindTheBird(_ face: Double) {
        let room = CGRect(x: 0, y: 0, width: 1000, height: 800), home = CGPoint(x: 500, y: 400), size = NSSize(width: 30, height: 14)
        let o = Indicator.birdLineOrigin(size: size, home: home, face: face, visible: room)
        let r = NSRect(origin: o, size: size)
        // Clear of the tail (about 3 points behind the centre) even with the bird leaning
        // its most toward it.
        let tail: CGFloat = 3 + BirdMotion.Hover.most
        #expect(face > 0 ? r.maxX < home.x - tail : r.minX > home.x + tail, "behind, clear of the tail")
        #expect(r.midY < home.y - 10 && r.minY > home.y - RecordingBird.box.height / 2 - 4, "low, by the tail")
    }

    /// Match the background looks under the waveform too, where `follow` actually draws
    /// its bars: by the bird on its side, or flipped where there is no room.
    @Test(arguments: [400.0, 760.1, 790.0, 30.0])
    func looksUnderTheWaveformToo(_ y: Double) {
        let room = CGRect(x: 0, y: 0, width: 1000, height: 800)
        for face: CGFloat in [1, -1] {
            let home = CGPoint(x: 500, y: y)
            let resting = NSRect(origin: RecordingBird.windowOrigin(for: home), size: BirdView.size)
            let bars = Indicator.bareBars(birdResting: resting, visible: room, spanOffset: RecordingBird.spanOffset(face: face))
            let looked = RecordingBird.lookedAt(home: home, room: room, face: face)
            #expect(looked.contains(bars))
            #expect(looked.minY <= home.y - RecordingBird.box.height * 0.4)
        }
    }

    @Test func goingMoves() {
        #expect(RecordingBird.Leave.nod.travel.dy > 0 && RecordingBird.Leave.nod.travel.dx > 0)
        #expect(RecordingBird.Leave.drop.travel.dy > RecordingBird.Leave.nod.travel.dy)
        #expect(RecordingBird.Leave.landed.travel == .zero && RecordingBird.Leave.landed.seconds < RecordingBird.Leave.fade.seconds)
    }

    @Test(arguments: [(0.0, "0:00"), (9.6, "0:09"), (75, "1:15")])
    func clock(_ s: Double, _ text: String) { #expect(BirdMotion.clock(s) == text) }

    /// Renders the heart through one beat, to see it pulse: HUM_HEART_BEAT=/tmp/beat.png swift test --filter heartBeatStrip
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_HEART_BEAT"] != nil))
    @MainActor func heartBeatStrip() throws {
        let cell = BirdView.size, scale: CGFloat = 4, frames = 8
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * scale) * frames, pixelsHigh: Int(cell.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.95, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh)).fill()
        let start = BirdMotion.openBeat + 0.45
        for f in 0..<frames {
            let v = BirdView(frame: NSRect(origin: .zero, size: cell))
            v.white = false
            v.show(phi: 0, amp: 0, face: 1, heart: BirdMotion.heartGrow(start, level: 0, phi: (0.78 + 0.2 * Double(f) / Double(frames)) * 2 * .pi), waves: [], clock: "")
            let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
            img.draw(in: NSRect(x: CGFloat(f) * cell.width * scale, y: 0, width: cell.width * scale, height: cell.height * scale))
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_HEART_BEAT"]!))
    }

    /// Renders each state as the app draws it, the bare waveform over the bird, on light
    /// and dark and in two styles: HUM_BIRD_MODES=/tmp/modes.png swift test --filter birdModes
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_BIRD_MODES"] != nil))
    @MainActor func birdModes() throws {
        let bird = BirdView.size, waveH = PillStyle.size.height, waveW = Indicator.bareWidth
        let birdY = (waveH + WaveView.bareBarHeight) / 2 + BirdView.gap - BirdView.margin
        // Room on the left for the time or note beside the waveform.
        let lineRoom: CGFloat = 64
        let cell = NSSize(width: max(bird.width, waveW) + 20 + 2 * lineRoom, height: birdY + bird.height - BirdView.clockHeight + 6), scale: CGFloat = 3
        let modes: [(Indicator.Mode, TimeInterval, Bool)] = [
            (.recording, 0, true), (.transcribing, 0.3, false), (.pasted, PillClock.fillIn / 2, false), (.sent, 0.1, false),
            (.copied, 0.1, false), (.armed, 0.1, false), (.ending, 0.1, false), (.micIssue, 0.1, false),
            (.nothing, 0.1, false), (.recording, -1, false), (.muted, 0.1, true), (.noMic, 0.1, false),
        ]
        let columns: [(white: Bool, wave: PillLook.Wave)] = [(false, .halftone), (true, .halftone), (false, .bars), (true, .bars)]
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * scale) * columns.count, pixelsHigh: Int(cell.height * scale) * modes.count,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let levels: [Float] = (0..<60).map { i in Float(0.35 + 0.3 * sin(Double(i) * 0.7) + 0.2 * sin(Double(i) * 2.3)) }
        let now = Date()
        for (c, col) in columns.enumerated() {
            for (r, m) in modes.enumerated() {
                let (mode, age, hovered) = m
                let origin = NSPoint(x: CGFloat(c) * cell.width * scale, y: CGFloat(modes.count - 1 - r) * cell.height * scale)
                (col.white ? NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 1) : NSColor(calibratedRed: 0.95, green: 0.95, blue: 0.96, alpha: 1)).setFill()
                NSRect(origin: origin, size: NSSize(width: cell.width * scale, height: cell.height * scale)).fill()
                let w = WaveView(frame: NSRect(x: 0, y: 0, width: waveW, height: waveH))
                var look = PillLook(); look.wave = col.wave
                w.look = look
                w.bare = true
                w.bareWhite = col.white
                let b = BirdView(frame: NSRect(origin: .zero, size: bird))
                b.white = col.white
                w.bareInk = b.ink
                w.preview(levels: levels, level: 0.5)
                w.mode = mode
                w.since = now.addingTimeInterval(-max(0, age))
                w.decodeStart = now.addingTimeInterval(-max(0, age))
                w.frozenNow = now
                if age < 0 { w.sinkFrom = now.addingTimeInterval(-WaveView.sinkSeconds / 2) }
                // Muted sinks flat over its first frames, then holds.
                if mode == .muted { for _ in 0..<40 { w.tick() } }
                let said = Indicator.birdSays(mode, white: col.white, note: nil, remaining: 5)
                b.note = said.note
                b.heartColour = said.heart
                b.showClock = hovered
                for _ in 0..<10 { b.show(phi: 0, amp: 0, face: 1, heart: Indicator.takeModes.contains(mode) ? 1.1 : nil, waves: [], clock: "1:42") }
                let wi = NSImage(size: w.bounds.size, flipped: w.isFlipped) { r in w.draw(r); return true }
                let bi = NSImage(size: bird, flipped: true) { r in b.draw(r); return true }
                let x0 = (cell.width - bird.width) / 2, waveX = x0 + bird.width / 2 + (RecordingBird.spanMid - 18) * RecordingBird.unit - waveW / 2
                // The canvas is y-up: place from the cell's top.
                func put(_ i: NSImage, x: CGFloat, top: CGFloat, size: NSSize) {
                    i.draw(in: NSRect(x: origin.x + x * scale, y: origin.y + (cell.height - top - size.height) * scale, width: size.width * scale, height: size.height * scale))
                }
                put(wi, x: waveX, top: 0, size: w.bounds.size)
                put(bi, x: x0, top: birdY, size: bird)
                // The time or note, behind the bird by its tail, as `Indicator.updateBirdLine`
                // puts it (worked in y-up, then from the cell's top).
                if let line = b.line {
                    let size = BirdLinePanel.LineView.size(line.text, keycap: line.keycap)
                    let lv = BirdLinePanel.LineView(frame: NSRect(origin: .zero, size: size))
                    lv.text = line.text; lv.keycap = line.keycap; lv.colour = line.colour
                    let li = NSImage(size: size, flipped: false) { r in lv.draw(r); return true }
                    let centreTop = birdY + BirdView.margin + RecordingBird.box.height / 2
                    let o = Indicator.birdLineOrigin(size: size, home: CGPoint(x: x0 + bird.width / 2, y: -centreTop), face: 1,
                                                     visible: CGRect(x: -1000, y: -1000, width: 3000, height: 3000))
                    put(li, x: o.x, top: -(o.y + size.height), size: size)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_MODES"]!))
    }

    /// Renders the bird over and under its waveform, placed by `Indicator.overBird`, on
    /// light and dark: HUM_BIRD_SIDES=/tmp/sides.png swift test --filter birdSides
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_BIRD_SIDES"] != nil))
    @MainActor func birdSides() throws {
        let room = CGRect(x: 0, y: 0, width: 300, height: 400), home = CGPoint(x: 150, y: 200)
        let resting = NSRect(origin: RecordingBird.windowOrigin(for: home), size: BirdView.size)
        let waveSize = NSSize(width: Indicator.bareWidth, height: PillStyle.size.height)
        let foot = (waveSize.height - WaveView.bareBarHeight) / 2
        let crop = CGRect(x: 60, y: 120, width: 180, height: 160), scale: CGFloat = 3
        let cells: [(above: Bool, white: Bool)] = [(true, false), (true, true), (false, false), (false, true)]
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(crop.width * scale) * cells.count, pixelsHigh: Int(crop.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let levels: [Float] = (0..<60).map { i in Float(0.35 + 0.3 * sin(Double(i) * 0.7) + 0.2 * sin(Double(i) * 2.3)) }
        for (c, cell) in cells.enumerated() {
            let dx = CGFloat(c) * crop.width * scale
            (cell.white ? NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 1) : NSColor(calibratedRed: 0.95, green: 0.95, blue: 0.96, alpha: 1)).setFill()
            NSRect(x: dx, y: 0, width: crop.width * scale, height: crop.height * scale).fill()
            let o = Indicator.overBird(resting: resting, visible: room, size: waveSize, lift: BirdView.gap - foot,
                                       spanOffset: RecordingBird.spanOffset(face: 1), birdAbove: cell.above)
            let w = WaveView(frame: NSRect(origin: .zero, size: waveSize))
            w.bare = true; w.bareWhite = cell.white
            let b = BirdView(frame: NSRect(origin: .zero, size: BirdView.size))
            b.white = cell.white
            w.bareInk = b.ink
            w.preview(levels: levels, level: 0.5)
            w.mode = Indicator.Mode.recording
            for _ in 0..<10 { b.show(phi: 0, amp: 0, face: 1, heart: 1.1, waves: [], clock: "0:12") }
            let wi = NSImage(size: waveSize, flipped: w.isFlipped) { r in w.draw(r); return true }
            let bi = NSImage(size: BirdView.size, flipped: true) { r in b.draw(r); return true }
            func put(_ i: NSImage, _ r: NSRect) {
                i.draw(in: NSRect(x: dx + (r.minX - crop.minX) * scale, y: (r.minY - crop.minY) * scale, width: r.width * scale, height: r.height * scale))
            }
            put(bi, resting)
            put(wi, NSRect(origin: o, size: waveSize))
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_SIDES"]!))
    }

    /// Renders single birds for the design canvas: HUM_BIRD_STATES=/tmp/dir swift test --filter birdStates
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_BIRD_STATES"] != nil))
    @MainActor func birdStates() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_STATES"]!)
        let cell = BirdView.size, scale: CGFloat = 4
        let amber = NSColor(srgbRed: 1, green: 0.72, blue: 0.2, alpha: 1)
        let looks: [(String, Bool, Int, Double, NSColor?, Double?)] = [
            ("rest-black", false, 0, 0, PillStyle.coral, nil), ("rest-white", true, 0, 0, PillStyle.coral, nil),
            ("down-black", false, 3, 0.7, PillStyle.coral, nil), ("up-black", false, 5, 0.7, PillStyle.coral, nil),
            ("amber-black", false, 0, 0, amber, nil), ("grey-black", false, 0, 0, NSColor(white: 0.6, alpha: 1), nil),
            ("noheart-black", false, 0, 0, nil, nil), ("mint-black", false, 0, 0, PillStyle.mint, nil),
            ("flush-black", false, 2, 0.6, nil, 0.12), ("down-white", true, 3, 0.7, PillStyle.coral, nil),
            ("violet-black", false, 0, 0, PillStyle.violet, nil),
        ]
        for (name, white, key, amp, heart, flush) in looks {
            let v = BirdView(frame: NSRect(origin: .zero, size: cell))
            v.white = white
            if let heart { v.heartColour = heart }
            v.show(phi: BirdFlight.phases[key], amp: amp, face: 1, heart: heart == nil ? nil : 1.1,
                   waves: flush.map { [.init(age: $0)] } ?? [], clock: "")
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * scale), pixelsHigh: Int(cell.height * scale),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
            img.draw(in: NSRect(x: 0, y: 0, width: cell.width * scale, height: cell.height * scale))
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + ".png"))
        }
    }

    /// Renders the bird through a wingbeat and a stop, to look at: HUM_BIRD_SHEET=/tmp/bird.png swift test --filter birdSheet
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_BIRD_SHEET"] != nil))
    @MainActor func birdSheet() throws {
        let cols = BirdFlight.keys, cell = BirdView.size, scale: CGFloat = 3
        let w = Int(cell.width * scale) * cols, h = Int(cell.height * scale) * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // Light on the left, dark on the right: it has to read on both.
        NSColor(calibratedRed: 0.95, green: 0.95, blue: 0.96, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w / 2, height: h).fill()
        NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 1).setFill()
        NSRect(x: w / 2, y: 0, width: w / 2, height: h).fill()
        for row in 0..<2 {
            for k in 0..<cols {
                let v = BirdView(frame: NSRect(origin: .zero, size: cell))
                v.appearance = NSAppearance(named: .aqua)
                v.white = k >= cols / 2
                v.showClock = true
                v.show(phi: BirdFlight.phases[k], amp: 0.7, face: k % 2 == 0 ? 1 : -1, tilt: CGFloat(k - 2) * 4, heart: row == 0 ? 1.1 : nil,
                       heartReveal: row == 0 ? Double(k + 1) / 6 : 1, waves: row == 0 ? [] : [.init(age: Double(k) * BirdMotion.flushPace * 0.25)], clock: "0:1\(k)")
                let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
                img.draw(in: NSRect(x: CGFloat(k) * cell.width * scale, y: CGFloat(1 - row) * cell.height * scale, width: cell.width * scale, height: cell.height * scale))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_SHEET"]!))
    }
}

/// Renders the menu's waveform icons and the other menu bar icons, to look at:
/// HUM_MENU_ICONS=/tmp/icons.png swift test --filter menuIcons
@MainActor struct MenuIconRenders {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_MENU_ICONS"] != nil)) func menuIcons() throws {
        let scale: CGFloat = 6, cell = NSSize(width: 40, height: 22)
        let dots: [MenuBarIcon.Dot] = [.idle, .dim, .recording, .armed, .ending, .transcribing, .landed]
        let cols = max(PillLook.Wave.allCases.count, dots.count)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * scale) * cols, pixelsHigh: Int(cell.height * scale) * 3,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill()
            func put(_ image: NSImage, col: Int, row: Int) {
                let s = image.size
                image.draw(in: NSRect(x: (CGFloat(col) * cell.width + (cell.width - s.width) / 2) * scale,
                                      y: (CGFloat(2 - row) * cell.height + (cell.height - s.height) / 2) * scale,
                                      width: s.width * scale, height: s.height * scale))
            }
            for (i, w) in PillLook.Wave.allCases.enumerated() { put(WaveView.menuIcon(w), col: i, row: 0) }
            for (i, d) in dots.enumerated() { put(MenuBarIcon.dot(d), col: i, row: 1) }
            put(MenuBarIcon.waveform(MiniWave.rest, light: nil), col: 0, row: 2)
            put(MenuBarIcon.waveform([0.3, 0.9, 0.5, 0.7, 0.4], light: PillStyle.coral), col: 1, row: 2)
            put(MenuBarIcon.waveform([0.3, 0.9, 0.5, 0.7, 0.4], light: PillStyle.ice), col: 2, row: 2)
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_MENU_ICONS"]!))
    }
}
