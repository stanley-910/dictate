import AppKit
import Testing
@testable import hum

/// The shroud behind the recording bird (`BirdShroud`) and the look it is built from.
@Suite struct BirdShroudTests {
    /// A patch of `w` by `h` cells over `rect`, each cell's grey from `grey(x, y)` (0...1).
    static func patch(_ w: Int = 10, _ h: Int = 10, rect: CGRect = CGRect(x: 0, y: 0, width: 100, height: 100),
                      _ grey: (Int, Int) -> Double) -> BirdBackdrop.Patch {
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let v = UInt8((grey(x, y) * 255).rounded()), o = (y * w + x) * 4
            rgba[o] = v; rgba[o + 1] = v; rgba[o + 2] = v
        } }
        return BirdBackdrop.Patch(rect: rect, width: w, height: h, rgba: rgba)
    }

    static func rng(_ seed: UInt64) -> some RandomNumberGenerator {
        struct G: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s } }
        return G(s: seed)
    }

    /// Over a backdrop of both light and dark, white ink and a dark cloud unless black
    /// needs clearly less cloud; a plain one by its luminance, as before.
    @Test func mixedBackdropLeansToADarkCloud() {
        let all = CGRect(x: 0, y: 0, width: 100, height: 100)
        let top = CGRect(x: 0, y: 50, width: 100, height: 50), low = CGRect(x: 0, y: 0, width: 100, height: 50)
        func white(_ p: BirdBackdrop.Patch, body: CGRect = top, wave: CGRect = low, was: Bool) -> Bool {
            BirdBackdrop.white(p, ink: all, parts: [body, wave], systemDark: false, wasWhite: was)
        }
        // A page over a black panel, the body on the page and the bars on the black: each
        // ink needs as much cloud, so white, even coming from black (the mean is 0.5).
        let split = Self.patch { _, y in y < 5 ? 1 : 0 }
        #expect(white(split, was: false))
        #expect(white(split, was: true))
        // A light page with a black strip at the bottom, body and bars on the page: black
        // needs no cloud.
        let strip = Self.patch { _, y in y < 8 ? 1 : 0 }
        let onPage = CGRect(x: 0, y: 30, width: 100, height: 70)
        #expect(!white(strip, body: onPage, wave: onPage, was: true))
        // Black needing about half the cloud white does: it keeps what it was.
        let half = Self.patch { x, y in y < 5 || x >= 5 ? 1 : 0 }
        #expect(white(half, was: true))
        #expect(!white(half, was: false))
        // Plain light or dark: by luminance.
        #expect(!white(Self.patch { _, _ in 0.95 }, was: true))
        #expect(white(Self.patch { _, _ in 0.05 }, was: false))
    }

    @Test func clashFollowsTheInk() {
        let all = CGRect(x: 0, y: 0, width: 100, height: 100)
        for (l, want) in [(0.25, 0.0), (0.425, 0.5), (0.6, 1.0)] {
            #expect(abs(BirdBackdrop.clash(Self.patch { _, _ in l }, in: all, white: true) - want) < 0.02)
        }
        for (l, want) in [(0.75, 0.0), (0.575, 0.5), (0.4, 1.0)] {
            #expect(abs(BirdBackdrop.clash(Self.patch { _, _ in l }, in: all, white: false) - want) < 0.02)
        }
        // Clamped per cell before the mean: half black, half white is half a clash.
        let half = Self.patch { x, _ in x < 5 ? 0 : 1 }
        #expect(abs(BirdBackdrop.clash(half, in: all, white: true) - 0.5) < 0.001)
        // Only the cells under the rect count (y up: the patch's top row is its maxY).
        let top = Self.patch { _, y in y < 5 ? 1 : 0 }
        #expect(BirdBackdrop.clash(top, in: CGRect(x: 0, y: 50, width: 100, height: 50), white: true) > 0.99)
        #expect(BirdBackdrop.clash(top, in: CGRect(x: 0, y: 0, width: 100, height: 50), white: true) < 0.01)
        #expect(BirdBackdrop.clash(top, in: CGRect(x: 500, y: 500, width: 10, height: 10), white: true) == 0)
    }

    @Test func needRisesQuickly() {
        #expect(BirdShroud.need(0.01) == 0)
        #expect(abs(BirdShroud.need(0.055) - 0.5) < 0.001)
        #expect(BirdShroud.need(0.10) == 1)
        var last: Float = 0
        for c in stride(from: 0.0, through: 0.2, by: 0.01) { let n = BirdShroud.need(c); #expect(n >= last); last = n }
    }

    @Test func groundIsPushedOnlyAsFarAsNeeded() {
        func lum(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        // White ink over half black: the darkest 40% is all black.
        #expect(lum(BirdBackdrop.ground(Self.patch { x, _ in x < 5 ? 0 : 1 }, white: true)) < 0.01)
        // Over mid grey, pushed down to 0.12 and no further.
        #expect(abs(lum(BirdBackdrop.ground(Self.patch { _, _ in 0.5 }, white: true)) - 0.12) < 0.005)
        // Black ink over a light page keeps the page; over grey, pushed up to 0.88.
        let page = BirdBackdrop.ground(Self.patch { _, _ in 0.96 }, white: false)
        #expect(abs(lum(page) - 0.96) < 0.01)
        #expect(abs(lum(BirdBackdrop.ground(Self.patch { _, _ in 0.5 }, white: false)) - 0.88) < 0.005)
        // A tint keeps its hue.
        var rgba = [UInt8](repeating: 255, count: 4 * 4)
        for o in stride(from: 0, to: 16, by: 4) { rgba[o] = 250; rgba[o + 1] = 240; rgba[o + 2] = 215 }
        let cream = BirdBackdrop.ground(BirdBackdrop.Patch(rect: CGRect(x: 0, y: 0, width: 4, height: 1), width: 4, height: 1, rgba: rgba), white: false)
        #expect(cream.x > cream.y && cream.y > cream.z)
    }

    @Test func patchMeanMatchesTheInkLook() {
        let p = Self.patch { _, y in y < 5 ? 1 : 0 }
        #expect(abs((p.luminance() ?? -1) - 0.5) < 0.001)
        #expect((p.luminance(in: CGRect(x: 0, y: 50, width: 100, height: 50)) ?? 0) > 0.99)
        #expect(p.luminance(in: CGRect(x: 300, y: 300, width: 5, height: 5)) == nil)
    }

    @Test func firstLookSnapsThenGathers() {
        var g = Self.rng(1)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(1, 0, 0), ground: SIMD3(0.1, 0.1, 0.1))
        #expect(c.weight == SIMD3(1, 0, 0) && c.revealTo == 1)
        // Later looks ease: about 64% of the way after 1.4 s of frames.
        c.look(need: SIMD3(0, 1, 0), ground: nil)
        for _ in 0..<42 { c.step(1.0 / 30, pose: 0, still: false) }
        #expect(c.weight.y > 0.58 && c.weight.y < 0.68)
        #expect(c.weight.x > 0.32 && c.weight.x < 0.42)
        for _ in 0..<600 { c.step(1.0 / 30, pose: 0, still: false) }
        #expect(c.weight == SIMD3(0, 1, 0))
        // No look: nothing wanted.
        c.look(need: nil, ground: nil)
        #expect(c.need == .zero)
    }

    @Test func revealEases() {
        var g = Self.rng(2)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(1, 1, 1), ground: SIMD3(0, 0, 0))
        c.step(BirdShroud.appear / 2, pose: 0, still: false)
        #expect(abs(c.reveal - 0.875) < 0.001)
        c.step(BirdShroud.appear, pose: 0, still: false)
        #expect(c.reveal == 1)
        c.show(0)
        c.step(BirdShroud.disappear / 2, pose: 0, still: false)
        #expect(abs(c.reveal - 0.875) < 0.001)
        c.step(BirdShroud.disappear, pose: 0, still: false)
        #expect(c.reveal == 0 && !c.visible(time: 1))
    }

    @Test func aLandingBeforeTheFirstLookKeepsItAway() {
        var g = Self.rng(4)
        var c = BirdShroud.Cloud(using: &g)
        c.land()
        c.look(need: SIMD3(1, 1, 1), ground: SIMD3(0, 0, 0))
        c.step(1, pose: 0, still: false)
        #expect(c.revealTo == 0 && c.reveal == 0 && !c.visible(time: 1))
    }

    @Test func aLookAfterTheLandingDoesNotGatherIt() {
        var g = Self.rng(8)
        var c = BirdShroud.Cloud(using: &g)
        // A clean backdrop, grown in, then the text lands and the page under it changes.
        c.look(need: .zero, ground: SIMD3(0.9, 0.9, 0.9))
        c.step(1, pose: 0, still: false)
        c.land()
        c.look(need: SIMD3(1, 1, 1), ground: SIMD3(0, 0, 0))
        for _ in 0..<30 {
            c.step(1.0 / 30, pose: 0, still: false)
            #expect(!c.visible(time: 1))
        }
        #expect(c.colour == SIMD3(0.9, 0.9, 0.9))
        // Landing midway through gathering holds what it had.
        var d = BirdShroud.Cloud(using: &g)
        d.look(need: SIMD3(0, 0, 0), ground: SIMD3(0, 0, 0))
        d.look(need: SIMD3(1, 0, 0), ground: nil)
        d.step(0.5, pose: 0, still: false)
        let held = d.weight
        d.land()
        d.look(need: SIMD3(1, 1, 1), ground: nil)
        d.step(0.5, pose: 0, still: false)
        #expect(d.weight == held)
    }

    @Test func reduceMotionSettlesAtOnce() {
        var g = Self.rng(9)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(0, 0, 0), ground: SIMD3(0.9, 0.9, 0.9))
        c.look(need: SIMD3(1, 0.5, 0), ground: SIMD3(0.1, 0.1, 0.1))
        c.step(1.0 / 30, pose: 0, still: true)
        #expect(c.weight == SIMD3(1, 0.5, 0) && c.colour == SIMD3(0.1, 0.1, 0.1))
        let once = c
        c.step(1.0 / 30, pose: 1, still: true)
        #expect(c == once)
    }

    @Test func colourSnapsOnTheFirstLookThenEases() {
        var g = Self.rng(5)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(1, 0, 0), ground: SIMD3(0.9, 0.9, 0.9))
        #expect(c.colour == SIMD3(0.9, 0.9, 0.9))
        c.look(need: SIMD3(1, 0, 0), ground: SIMD3(0.1, 0.1, 0.1))
        c.step(BirdShroud.tint, pose: 0, still: false)
        #expect(c.colour.x == 0.1)
        c.look(need: SIMD3(1, 0, 0), ground: SIMD3(0.9, 0.9, 0.9))
        c.step(0.3, pose: 0, still: false)
        #expect(c.colour.x > 0.4 && c.colour.x < 0.6)
        for _ in 0..<300 { c.step(1.0 / 30, pose: 0, still: false) }
        #expect(c.colour == SIMD3(0.9, 0.9, 0.9))
    }

    @Test func reduceMotionRevealsAtOnce() {
        var g = Self.rng(6)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(1, 0, 0), ground: SIMD3(0, 0, 0))
        c.step(1.0 / 30, pose: 0, still: true)
        #expect(c.reveal == 1)
        c.land()
        c.step(1.0 / 30, pose: 0, still: true)
        #expect(c.reveal == 0)
    }

    @Test func aTimeOnlyNeedShowsOnlyWithTheTime() {
        let room = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 700, y: 400)
        var g = Self.rng(7)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(0, 0, 1), ground: SIMD3(0, 0, 0))
        c.step(2, pose: 0, still: false)
        let s = BirdShroud.spot(home: home, face: 1, wave: CGRect(x: 650, y: 340, width: 100, height: 22), line: nil, room: room)
        #expect(!c.visible(time: 0))
        #expect(BirdShroud.field(c, s, line: 0).allSatisfy { $0 == 0 })
        #expect(c.visible(time: 1))
    }

    /// Where the cloud's weight sits, in window points from the top left.
    static func centroid(_ f: [Float]) -> CGPoint {
        let w = BirdShroud.grid(BirdShroud.size).w, g = Double(BirdShroud.cell)
        var x = 0.0, y = 0.0, t = 0.0
        for (o, a) in f.enumerated() where a > 0 { x += Double(o % w) * g * Double(a); y += Double(o / w) * g * Double(a); t += Double(a) }
        return CGPoint(x: x / t, y: y / t)
    }

    @Test func eachLobeSitsOverItsPart() {
        let room = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 700, y: 400)
        for face: CGFloat in [1, -1] {
            for above in [false, true] {
                let r = NSRect(origin: RecordingBird.windowOrigin(for: home), size: BirdView.size)
                var bars = Indicator.bareBars(birdResting: r, visible: room, spanOffset: RecordingBird.spanOffset(face: face))
                if above { bars.origin.y = home.y + (home.y - bars.midY) - bars.height / 2 }
                let s = BirdShroud.spot(home: home, face: face, wave: bars, line: nil, room: room)
                for part in [s.body, s.wave, s.time] { #expect(s.frame.contains(CGPoint(x: part.midX, y: part.midY))) }
                for (i, rect) in [s.body, s.wave, s.time].enumerated() {
                    var g = Self.rng(UInt64(20 + i))
                    var c = BirdShroud.Cloud(using: &g)
                    var need = SIMD3<Float>(0, 0, 0); need[i] = 1
                    c.look(need: need, ground: SIMD3(0, 0, 0))
                    c.step(2, pose: 0, still: false)
                    let m = Self.centroid(BirdShroud.field(c, s, line: 1)), want = s.local(CGPoint(x: rect.midX, y: rect.midY))
                    #expect(abs(m.x - want.x) < 30 && abs(m.y - want.y) < 30, "part \(i) face \(face) above \(above): \(m) vs \(want)")
                }
            }
        }
    }

    @Test func patchCellsFollowAnOffsetNonSquarePatch() {
        // 4 by 2 cells over 40 by 10 points at (100, 200): the top row is y 205...210.
        let p = Self.patch(4, 2, rect: CGRect(x: 100, y: 200, width: 40, height: 10)) { x, y in x == 3 && y == 0 ? 1 : 0 }
        #expect((p.luminance(in: CGRect(x: 130, y: 205, width: 10, height: 5)) ?? 0) > 0.999)
        #expect(p.luminance(in: CGRect(x: 130, y: 200, width: 10, height: 5)) == 0)
        #expect(p.luminance(in: CGRect(x: 100, y: 205, width: 10, height: 5)) == 0)
        // Partly off the patch: only the cells under it.
        #expect((p.luminance(in: CGRect(x: 135, y: 205, width: 100, height: 100)) ?? 0) > 0.999)
    }

    @Test func grainStepsWithThePoseAndHoldsStill() {
        var g = Self.rng(3)
        var c = BirdShroud.Cloud(using: &g)
        c.step(1.0 / 30, pose: 5, still: false)
        let seed = c.seed, z = c.z
        c.step(1.0 / 30, pose: 5, still: false)
        #expect(c.seed == seed && c.z > z)
        c.step(1.0 / 30, pose: 6, still: false)
        #expect(c.seed != seed)
        // Reduce Motion: noise and grain hold.
        let held = (c.seed, c.z)
        c.step(1.0 / 30, pose: 9, still: true)
        #expect(c.seed == held.0 && c.z == held.1)
    }

    @Test func spotFollowsTheBird() {
        let room = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 700, y: 400)
        let under = CGRect(x: 650, y: 340, width: 100, height: 22), over = CGRect(x: 650, y: 440, width: 100, height: 22)
        let right = BirdShroud.spot(home: home, face: 1, wave: under, line: nil, room: room)
        let b = right.local(home)
        #expect(abs(b.x - BirdShroud.centre.x) <= 1 && abs(b.y - BirdShroud.centre.y) <= 1)
        let left = BirdShroud.spot(home: home, face: -1, wave: under, line: nil, room: room)
        #expect(abs(left.local(home).x - (BirdShroud.size.width - BirdShroud.centre.x)) <= 1)
        let up = BirdShroud.spot(home: home, face: 1, wave: over, line: nil, room: room)
        #expect(abs(up.local(home).y - (BirdShroud.size.height - BirdShroud.centre.y)) <= 1)
        // Body, waveform and time all inside the window, the time behind the tail.
        for s in [right, left, up] {
            for r in [s.body, s.wave, s.time] { #expect(s.frame.contains(CGPoint(x: r.midX, y: r.midY))) }
        }
        #expect(right.time.midX < home.x && left.time.midX > home.x)
        // A real line's frame is used as it is.
        let long = CGRect(x: 560, y: 360, width: 120, height: 18)
        #expect(BirdShroud.spot(home: home, face: 1, wave: under, line: long, room: room).time == long.insetBy(dx: -2, dy: -2))
    }

    @Test func fieldAndPixelsStayInBounds() {
        let room = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 700, y: 400)
        let (w, h) = BirdShroud.grid(BirdShroud.size)
        for seed in 1...6 {
            var g = Self.rng(UInt64(seed))
            var c = BirdShroud.Cloud(using: &g)
            let face: CGFloat = seed % 2 == 0 ? 1 : -1
            let wave = seed % 3 == 0 ? CGRect(x: 650, y: 440, width: 100, height: 22) : CGRect(x: 650, y: 340, width: 100, height: 22)
            let s = BirdShroud.spot(home: home, face: face, wave: wave, line: nil, room: room)
            // Nothing wanted: nothing there.
            #expect(BirdShroud.field(c, s, line: 1).allSatisfy { $0 == 0 })
            c.look(need: SIMD3(1, 1, 1), ground: SIMD3(0.9, 0.9, 0.88))
            c.step(2, pose: 1, still: false)
            let f = BirdShroud.field(c, s, line: 1)
            #expect(f.allSatisfy { $0 >= 0 && $0 <= 1 })
            #expect(f.contains { $0 > 0.5 })
            // Nothing at the window's edge.
            for i in 0..<w { #expect(f[i] == 0 && f[(h - 1) * w + i] == 0) }
            for j in 0..<h { #expect(f[j * w] == 0 && f[j * w + w - 1] == 0) }
            let px = BirdShroud.pixels(f, c, size: BirdShroud.size)
            #expect(px.count == Int(BirdShroud.size.width * BirdShroud.size.height) * 4)
            let alphas = stride(from: 3, to: px.count, by: 4).map { px[$0] }
            #expect(alphas.max()! <= 245)
            // Premultiplied: no colour without alpha.
            for o in stride(from: 0, to: px.count, by: 4) where px[o + 3] == 0 { #expect(px[o] == 0 && px[o + 1] == 0 && px[o + 2] == 0) }
            // The same input gives the same bytes.
            #expect(BirdShroud.pixels(f, c, size: BirdShroud.size) == px)
        }
    }

    /// A rewind panel by a bird resting at (700, 400), its words under the bars.
    static let rewindPanel = CGRect(x: 560, y: 300, width: 420, height: 66)

    /// A patch over `frame` at 2 points a cell: a light page left of `edge`, dark desktop right of it.
    static func page(_ frame: CGRect, edge: CGFloat) -> BirdBackdrop.Patch {
        let w = Int(frame.width / 2), h = Int(frame.height / 2)
        return patch(w, h, rect: frame) { x, _ in frame.minX + CGFloat(x) * 2 + 1 < edge ? 0.97 : 0.1 }
    }

    /// The rewind spot over a page whose edge cuts the panel at x 900, black ink, and its
    /// field after the map has gathered.
    static func rewindOverAnEdge() -> (BirdShroud.Spot, BirdShroud.Cloud, BirdShroud.Need, [Float]) {
        let room = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 700, y: 400)
        let s = BirdShroud.spot(home: home, face: 1, wave: CGRect(x: 650, y: 340, width: 100, height: 22), line: nil, room: room, rewind: rewindPanel)
        let map = BirdShroud.need(page(s.frame, edge: 900), rewind: s, white: false)
        var g = rng(30)
        var c = BirdShroud.Cloud(using: &g)
        c.look(need: SIMD3(0, map.v.max()!, 0), ground: SIMD3(0.97, 0.97, 0.97))
        c.step(2, pose: 0, still: false)
        return (s, c, map, BirdShroud.field(c, s, line: 0, map: map))
    }

    @Test func midRewindItGathersOnlyWhereThePanelClashes() {
        let (s, _, map, f) = Self.rewindOverAnEdge()
        #expect(s.rewind && s.frame.contains(Self.rewindPanel) && s.frame.contains(s.body))
        #expect(map.v.max()! > 0.99)
        let w = BirdShroud.grid(s.frame.size).w, cell = BirdShroud.cell
        var overPage: Float = 0, overDesk: Float = 1, pastPanel: Float = 0
        for (o, a) in f.enumerated() {
            let p = CGPoint(x: s.frame.minX + CGFloat(o % w) * cell, y: s.frame.maxY - CGFloat(o / w) * cell)
            let panel = Self.rewindPanel
            // Over the light page, well inside: black ink reads, nothing is needed.
            if p.x < 860, panel.insetBy(dx: 4, dy: 4).contains(p) { overPage = max(overPage, a) }
            // Over the dark desktop, inside the panel: whole.
            if p.x > 912, panel.insetBy(dx: 8, dy: 10).contains(p) { overDesk = min(overDesk, a) }
            // Well past the panel, over or under it: nothing.
            if p.y > panel.maxY + 30 || p.y < panel.minY - 30 { pastPanel = max(pastPanel, a) }
        }
        #expect(overPage == 0, "over the page \(overPage)")
        #expect(overDesk > 0.4, "over the desktop \(overDesk)")
        #expect(pastPanel == 0, "past the panel \(pastPanel)")
        // Over a calm backdrop there is no map to follow: nothing at all.
        let calm = BirdShroud.need(Self.page(s.frame, edge: 5000), rewind: s, white: false)
        #expect(calm.v.allSatisfy { $0 == 0 })
        let h = f.count / w
        for i in 0..<w { #expect(f[i] == 0 && f[(h - 1) * w + i] == 0) }
    }

    @Test func aNewPoseRollsNewGrain() {
        // The new seed is not the next step of the pixels' own sequence, which would only
        // shift the old grain a pixel.
        var s: UInt32 = 12345
        for _ in 0..<100 {
            let n = BirdShroud.mix(s)
            #expect(n != s &* 1664525 &+ 1013904223 && n != s)
            s = n
        }
        let field = [Float](repeating: 0.5, count: BirdShroud.grid(BirdShroud.size).w * BirdShroud.grid(BirdShroud.size).h)
        var g = Self.rng(40)
        var c = BirdShroud.Cloud(using: &g)
        let a = BirdShroud.pixels(field, c, size: BirdShroud.size)
        c.step(1.0 / 30, pose: 7, still: false)
        let b = BirdShroud.pixels(field, c, size: BirdShroud.size)
        // Not the same alphas, nor the same shifted by a pixel.
        let al = stride(from: 3, to: 4000, by: 4).map { a[$0] }, bl = stride(from: 3, to: 4000, by: 4).map { b[$0] }
        #expect(al != bl && Array(al.dropFirst()) != Array(bl.dropLast()))
    }

    @Test func pixelsAtTheScreensScale() {
        let field = [Float](repeating: 0.5, count: BirdShroud.grid(BirdShroud.size).w * BirdShroud.grid(BirdShroud.size).h)
        var g = Self.rng(41)
        let c = BirdShroud.Cloud(using: &g)
        let px = BirdShroud.pixels(field, c, size: BirdShroud.size, scale: 2)
        #expect(px.count == Int(BirdShroud.size.width * BirdShroud.size.height) * 16)
        #expect(BirdShroud.image(px, size: BirdShroud.size, scale: 2)?.width == Int(BirdShroud.size.width) * 2)
    }

    /// Renders a rewind over a page's edge at 2x: HUM_SHROUD_REWIND=/tmp/r.png swift test --filter rewindStrip
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_SHROUD_REWIND"] != nil))
    func rewindStrip() throws {
        let (s, c, map, f) = Self.rewindOverAnEdge()
        _ = map
        let t0 = DispatchTime.now().uptimeNanoseconds
        let img = BirdShroud.image(BirdShroud.pixels(f, c, size: s.frame.size, scale: 2), size: s.frame.size, scale: 2)!
        print(String(format: "SHROUD rewind pixels ms %.2f for %.0fx%.0f at 2x", Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6, s.frame.width, s.frame.height))
        let W = Int(s.frame.width) * 2, H = Int(s.frame.height) * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .none
        let edge = (900 - s.frame.minX) * 2
        NSColor(white: 0.97, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: edge, height: CGFloat(H)).fill()
        NSColor(white: 0.1, alpha: 1).setFill(); NSRect(x: edge, y: 0, width: CGFloat(W) - edge, height: CGFloat(H)).fill()
        // The panel's words and bars, in black ink.
        let p = Self.rewindPanel, px = (p.minX - s.frame.minX) * 2, py = (p.minY - s.frame.minY) * 2
        NSImage(cgImage: img, size: NSSize(width: W, height: H)).draw(in: NSRect(x: 0, y: 0, width: W, height: H))
        NSColor(white: 0.12, alpha: 1).setFill()
        for k in 0..<60 { NSRect(x: px + CGFloat(k) * 14, y: py + 80, width: 9, height: CGFloat(8 + (k * 7) % 22)).fill() }
        NSRect(x: px + 20, y: py + 20, width: p.width * 2 - 40, height: 22).fill()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_SHROUD_REWIND"]!))
    }

    /// Renders the shroud over a page and a dark card, and times it:
    /// HUM_SHROUD=/tmp/shroud.png swift test --filter shroudStrip
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_SHROUD"] != nil))
    @MainActor func shroudStrip() throws {
        let room = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 700, y: 400)
        let wave = Indicator.bareBars(birdResting: NSRect(origin: RecordingBird.windowOrigin(for: home), size: BirdView.size),
                                      visible: room, spanOffset: RecordingBird.spanOffset(face: 1))
        let s = BirdShroud.spot(home: home, face: 1, wave: wave, line: nil, room: room)
        let cases: [(SIMD3<Float>, SIMD3<Float>, CGFloat)] = [
            (SIMD3(1, 1, 1), SIMD3(0.97, 0.97, 0.96), 0.97),  // black ink on a page
            (SIMD3(0.1, 1, 0.15), SIMD3(0.1, 0.1, 0.1), 0.15),  // white ink over a title: the waveform needs it
            (SIMD3(1, 1, 1), SIMD3(0.06, 0.06, 0.06), 0.97),  // white ink over a page
        ]
        let W = Int(BirdShroud.size.width), H = Int(BirdShroud.size.height), scale = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * scale * cases.count, pixelsHigh: H * scale, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .none
        var times: [Double] = []
        for (n, (need, ground, bg)) in cases.enumerated() {
            var g = Self.rng(UInt64(n + 11))
            var c = BirdShroud.Cloud(using: &g)
            c.look(need: need, ground: ground)
            c.step(2, pose: 1, still: false)
            var img: CGImage?
            for k in 0..<30 {
                c.step(1.0 / 30, pose: k / 2, still: false)
                let t0 = DispatchTime.now().uptimeNanoseconds
                img = BirdShroud.image(BirdShroud.pixels(BirdShroud.field(c, s, line: 1), c, size: s.frame.size, scale: 2), size: s.frame.size, scale: 2)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
            }
            let cell = NSRect(x: n * W * scale, y: 0, width: W * scale, height: H * scale)
            NSColor(white: bg, alpha: 1).setFill(); cell.fill()
            // Lines of "text" under it.
            NSColor(white: bg > 0.5 ? 0.2 : 0.92, alpha: 1).setFill()
            for row in stride(from: 40, to: H * scale - 20, by: 34) { NSRect(x: cell.minX + 20, y: CGFloat(row), width: cell.width - 40, height: 12).fill() }
            NSImage(cgImage: img!, size: cell.size).draw(in: cell)
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_SHROUD"]!))
        let sorted = times.sorted()
        print(String(format: "SHROUD render ms: median %.2f, p90 %.2f, max %.2f", sorted[sorted.count / 2], sorted[sorted.count * 9 / 10], sorted.last!))
    }
}
