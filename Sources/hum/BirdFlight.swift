import Foundation

/// The menu bar bird in flight. Its wings beat while you talk and land on the
/// icon pose when you stop. The dots never move: each pose re-screens the
/// wings onto the same halftone grid as `BirdDots`. The stroke follows slow
/// motion footage of hovering hummingbirds. Each wingtip leads and the wing
/// turns about its shoulder to follow it. Down, the tip travels a shallow line
/// from the top left, just in front of the shoulder, to forward under the
/// beak: the wing twists, flares at the elbow and points at you in the
/// middle, so it never swings round past the belly. Up, the shoulder opens
/// and the wing sweeps straight back at shoulder height, spreads wide behind,
/// then turns over and lifts to the top. The near wing is drawn in front of
/// the body, in a lighter tone over it, and the far wing peeks out above it
/// at the bottom. A stroke is shown as a few `phases`, held on twos, as
/// hand-drawn animation is. Prototyped on the design canvas ("Menu bar bird ·
/// flight").
enum BirdFlight {
    /// The poses of a stroke, as phases: top (the icon pose), turning, down
    /// and forward, forward (the bottom), coming up, spread back. The top and
    /// the bottom are each held a beat longer.
    static let phases: [Double] = [0, 0.4 * .pi, 0.78 * .pi, .pi, 1.18 * .pi, 1.6 * .pi]
    static var keys: Int { phases.count }
    /// The pose at the bottom of the stroke.
    static let bottomKey = 3
    /// Frames a second: each pose is held on twos.
    static let fps: Double = 12

    /// The pose for key `key` (0 = the icon pose) at stroke size `amp` (0...1),
    /// as dots in `BirdDots` units.
    static func pose(key: Int, amp: Double) -> [(CGFloat, CGFloat, CGFloat)] {
        pose(phi: phases[key], amp: amp)
    }

    /// How far the body rises at a pose, in dots: it lifts on the downstroke.
    static func bob(key: Int, amp: Double) -> Double {
        shape.bob * amp * -sin(phases[key])
    }

    /// The key a stroke phase (radians) shows.
    static func key(_ phi: Double) -> Int {
        func gap(_ q: Double) -> Double {
            let d = (phi - q).truncatingRemainder(dividingBy: 2 * .pi)
            return abs(d > .pi ? d - 2 * .pi : d < -.pi ? d + 2 * .pi : d)
        }
        return phases.indices.min { gap(phases[$0]) < gap(phases[$1]) } ?? 0
    }

    // MARK: shape

    private struct Shape {
        var sweep = 0.95, feather = 0.55, flex = 0.55, bob = 0.35
    }
    private static let shape = Shape()

    private static let gw = 36, gh = 28
    typealias Grid = [[Double]]

    private struct Wing {
        /// Shoulder, and the unit axis from it to the tip at rest.
        let pivot: (Double, Double), axis: (Double, Double)
        let a0: Double, span: Double, length: Double, end: Double, lag: Double, bendScale: Double
        /// How sharply the tip narrows to a point at the bottom.
        let taper: Double
    }

    /// Which part of the rest bird the coarse cell centred on (x, y) belongs to. The gap
    /// of faint dots from (10, 6.5) to (16, 11.5) splits the wings.
    enum Part: UInt8 { case body, far, near, beak }
    static func part(_ x: Double, _ y: Double) -> Part {
        func side(_ x: Double, _ y: Double) -> Double { (x - 10) * 5 - (y - 6.5) * 6 }
        if y < 13.6 && x < 14.6 && side(x, y) < 0 { return .far }
        if y < 11.6 && x < 17.6 && side(x, y) >= 0 && !(x > 16.6 && y > 8.6) { return .near }
        return .body
    }

    /// The rest bird cut in three, screened `scale` cells to a dot: the body, the far wing
    /// (tip at the left) and the near wing (tip at the top), as density grids.
    struct Screen {
        let scale: Int
        let body: Grid, far: Grid, near: Grid

        /// The menu bar's screen, one cell to a dot.
        static let coarse: Screen = {
            let empty = Grid(repeating: [Double](repeating: 0, count: gw), count: gh)
            var body = empty, far = empty, near = empty
            for (cx, cy, cr) in BirdDots.coarse {
                let x = Double(cx), y = Double(cy)
                let d = min(1, pow(Double(cr) / 0.58, 2)), gx = Int(x), gy = Int(y)
                switch part(x, y) {
                case .far: far[gy][gx] = d
                case .near: near[gy][gx] = d
                default: body[gy][gx] = d
                }
            }
            return Screen(scale: 1, body: body, far: far, near: near)
        }()

        /// The art at `BirdArt.scale` cells to a dot, for the larger recording bird. Each
        /// cell takes the part of the coarse cell it sits in, and only cells under a coarse
        /// dot are kept, so the outline and the split match the menu bar bird's; the beak
        /// is the art's own, with the head.
        static let fine: Screen = {
            let s = BirdArt.scale, w = gw * s, h = gh * s
            let empty = Grid(repeating: [Double](repeating: 0, count: w), count: h)
            var body = empty, far = empty, near = empty
            var inked = Set<Int>()
            for (cx, cy, _) in BirdDots.coarse { inked.insert(Int(cx) * 100 + Int(cy)) }
            for (j, row) in BirdArt.density.enumerated() {
                let hex = Array(row.utf8), beak = Array(BirdArt.beak[j].utf8)
                for i in 0..<BirdArt.cols {
                    let v = Double(UInt8(String(decoding: hex[i * 2..<i * 2 + 2], as: UTF8.self), radix: 16) ?? 0) / 255
                    guard v > 0 else { continue }
                    let ci = i / s, cj = j / s
                    if beak[i] == UInt8(ascii: "k") { body[j][i] = v; continue }
                    guard inked.contains(ci * 100 + cj) else { continue }
                    switch part(Double(ci) + 0.5, Double(cj) + 0.5) {
                    case .far: far[j][i] = v
                    case .near: near[j][i] = v
                    default: body[j][i] = v
                    }
                }
            }
            return Screen(scale: s, body: body, far: far, near: near)
        }()
    }

    /// The wings' shapes in motion, and the coarse screen's beak, laid out along its own line.
    private static let parts: (far: Wing, near: Wing, beak: [(CGFloat, CGFloat, CGFloat)]) = {
        // The fine beak rides with the body as it is.
        let beak = BirdDots.fine
        func unit(_ x: Double, _ y: Double) -> (Double, Double) { let l = hypot(x, y); return (x / l, y / l) }
        let nAxis = unit(8.5 - 16.4, 1.5 - 10.6), nA0 = atan2(nAxis.1, nAxis.0)
        let nSpan = 186 * Double.pi / 180, nEnd = 1.35, nLen = 13.2
        let nearWing = Wing(pivot: (16.4, 10.6), axis: nAxis, a0: nA0, span: nSpan, length: nLen, end: nEnd,
                            lag: 0, bendScale: 1, taper: 0)
        // The far tip lands 1.5 dots behind the near one and 4.5 dots higher,
        // peeking up past the belly so the two wings read as separate curves.
        let bend = shape.flex * 0.32 * 0.45 * 0.55
        let thN = nA0 - nSpan * (1 + bend)
        let tx = 16.4 + cos(thN) * nLen * nEnd - 1.5, ty = 10.6 + sin(thN) * nLen * nEnd - 4.5
        let fAxis = unit(1.5 - 15.2, 6.2 - 12.4), fA0 = atan2(fAxis.1, fAxis.0)
        let dx = tx - 15.2, dy = ty - 12.4
        var fSpan = fA0 - atan2(dy, dx)
        while fSpan <= 0 { fSpan += 2 * .pi }
        // The far wing bows less than the near one, so the two track each other.
        let farWing = Wing(pivot: (15.2, 12.4), axis: fAxis, a0: fA0, span: fSpan / (1 + bend * 0.4),
                           length: 14, end: max(0.4, hypot(dx, dy) / 14), lag: 0.15, bendScale: 0.4, taper: 0.75)
        return (farWing, nearWing, beak)
    }()

    /// The grid's density at (x, y) in dots, between cell centres; `scale` cells to a dot.
    private static func sample(_ g: Grid, _ scale: Int, _ x: Double, _ y: Double) -> Double {
        let sc = Double(scale), fx = x * sc - 0.5, fy = y * sc - 0.5, x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let tx = fx - Double(x0), ty = fy - Double(y0), w = gw * scale, h = gh * scale
        func at(_ i: Int, _ j: Int) -> Double { j >= 0 && j < h && i >= 0 && i < w ? g[j][i] : 0 }
        return (at(x0, y0) * (1 - tx) + at(x0 + 1, y0) * tx) * (1 - ty) + (at(x0, y0 + 1) * (1 - tx) + at(x0 + 1, y0 + 1) * tx) * ty
    }

    /// Where a wing is at phase `p`: its turn from rest, length and width as
    /// fractions of rest, how much its tip trails, how much the inner wing
    /// flares and the tip narrows, and whether it is in front of the body.
    private struct Stroke {
        var turn: Double, length: Double, width: Double, bend: Double, front: Bool, flare: Double, taper: Double
    }

    private static func gauss(_ x: Double, _ c: Double, _ w: Double) -> Double { exp(-pow((x - c) / w, 2)) }
    private static func smooth(_ a: Double) -> Double { a * a * (3 - 2 * a) }

    private static func stroke(_ w: Wing, _ p: Double, _ amp: Double) -> Stroke {
        let s = shape
        let kmax = min(1, s.sweep * amp * 1.6)
        let sp = sin(p), down = sp >= 0, u = (1 - cos(p)) / 2
        // 0 at rest, 1 at the bottom; coming back it rises early.
        let k = kmax * (down ? u : pow(u, 3)), kn = k / max(kmax, 1e-6)
        let (px, py) = w.pivot
        let rest = (px + w.axis.0 * w.length, py + w.axis.1 * w.length)
        let ae = w.a0 - w.span
        let end = (px + cos(ae) * w.length * w.end, py + sin(ae) * w.length * w.end)
        var tip: (Double, Double), q = 0.0
        if down {
            // The tip leads along a shallow line from rest to forward, passing just in front
            // of the shoulder; the wing turns about the shoulder to follow it.
            let lx = end.0 - rest.0, ly = end.1 - rest.1, ll = max(1e-6, hypot(lx, ly))
            let sag = 4.5 * kmax * sin(.pi * kn)
            tip = (rest.0 + lx * k - ly / ll * sag, rest.1 + ly * k + lx / ll * sag)
        } else {
            // Up: the shoulder opens and the wing sweeps straight back at shoulder height,
            // leading edge first, and spreads wide; then it turns over and lifts to the top.
            // Worked out for a full stroke, then scaled to this one.
            q = 1 - u
            let bth = 1.03 * Double.pi, bl = w.length * 1.05
            let back = (px + cos(bth) * bl, py + sin(bth) * bl)
            var full: (Double, Double)
            if q < 0.55 {
                let e = smooth(q / 0.55)
                let bx = back.0 - end.0, by = back.1 - end.1, bn = max(1e-6, hypot(bx, by))
                let lift = -1.5 * sin(.pi * e) // passes just above the shoulder
                full = (end.0 + bx * e + by / bn * lift, end.1 + by * e - bx / bn * lift)
            } else {
                let e = smooth((q - 0.55) / 0.45)
                var d = w.a0 - bth
                while d > .pi { d -= 2 * .pi }
                while d < -.pi { d += 2 * .pi }
                let ang = bth + d * e, len = bl + (w.length - bl) * e
                full = (px + cos(ang) * len, py + sin(ang) * len)
            }
            tip = (rest.0 + (full.0 - rest.0) * kmax, rest.1 + (full.1 - rest.1) * kmax)
        }
        let vx = tip.0 - px, vy = tip.1 - py
        let length = hypot(vx, vy) / w.length, th = atan2(vy, vx)
        // The wing stays straight through the twist; it bows only as it reaches the
        // front, and a little on the way back up.
        let keep = down ? 1 : 0.3 + 0.7 * u * u
        let straight = down ? pow(kn, 3) : 0.25
        let bend = s.flex * kmax * w.span * 0.32 * (sp + 0.45 * cos(p)) * (1 - 0.45 * k) * keep * w.bendScale * straight
        let flip = gauss(p.truncatingRemainder(dividingBy: 2 * .pi), .pi, 0.5)
        let kW = s.feather * min(1, amp * 1.6)
        // Down: it turns a little edge-on as it twists, and fans open broad at the bottom.
        // Up: edge-on as it opens, then spread wide behind.
        let twist = down ? gauss(kn, 0.45, 0.2) * kmax : 0
        let width = down
            ? max(0.28, 1 - kW * 0.2 * flip - 0.2 * twist + 0.25 * kmax * pow(kn, 6))
            : 1 + kmax * (0.2 * gauss(q, 0.6, 0.2) - 0.3 * gauss(q, 0.2, 0.12))
        // Pointing at you, a wing shows its face: short and broad, with the elbow flared.
        let faceOn = max(0, 0.75 - length)
        let flare = 0.9 * twist + 1.2 * faceOn + (down ? 0 : 0.6 * kmax * gauss(q, 0.3, 0.2))
        return Stroke(turn: th - w.a0, length: max(0.3, length), width: width * (1 + 0.5 * faceOn), bend: bend,
                      front: (down && k > 0.12) || (!down && q < 0.5 && kmax > 0.3),
                      flare: flare, taper: down ? w.taper * kmax * pow(kn, 4) : 0)
    }

    /// How much of wing `w` covers the point (x, y) in stroke `s`.
    private static func cover(_ w: Wing, _ grid: Grid, _ scale: Int, _ s: Stroke, _ x: Double, _ y: Double) -> Double {
        let vx = x - w.pivot.0, vy = y - w.pivot.1
        let f = min(1.3, hypot(vx, vy) / (w.length * s.length)), ang = -(s.turn + s.bend * f * f)
        let c = cos(ang), sn = sin(ang)
        let rx = vx * c - vy * sn, ry = vx * sn + vy * c
        let (ux, uy) = w.axis
        // Undo the foreshortening, the width, the elbow's flare and the tip's taper.
        let across = s.width * (1 + s.flare * max(0, 1 - f * 1.4)) * max(0.2, 1 - s.taper * max(0, (f - 0.45) / 0.55))
        let a = (rx * ux + ry * uy) / s.length, b = (-rx * uy + ry * ux) / across
        return sample(grid, scale, w.pivot.0 + a * ux - b * uy, w.pivot.1 + a * uy + b * ux) * (0.55 + 0.45 * s.width)
    }

    static func pose(phi: Double, amp: Double) -> [(CGFloat, CGFloat, CGFloat)] {
        guard amp > 0 else { return BirdDots.dots }
        var out = dots(phi: phi, amp: amp, screen: .coarse).map { ($0.x, $0.y, $0.r) }
        // The body is drawn `bob` lower (it is sampled at y - bob), so the beak moves with it.
        let bob = CGFloat(shape.bob * amp * -sin(phi))
        for (x, y, r) in parts.beak { out.append((x, y + bob, r)) }
        return out
    }

    /// A dot of a pose, in `BirdDots` units, and the part it shows.
    struct Dot: Equatable {
        let x: CGFloat, y: CGFloat, r: CGFloat
        let part: Part
    }

    /// How far the body rises at phase `phi` and stroke size `amp`, in dots.
    static func bob(phi: Double, amp: Double) -> Double { shape.bob * amp * -sin(phi) }

    /// The pose at phase `phi` and stroke size `amp`, screened on `screen`'s grid: each
    /// cell a dot sized by how much ink falls in it. The coarse screen's beak is not
    /// among them (`pose` adds it); the fine screen's is, from the art.
    static func dots(phi: Double, amp: Double, screen: Screen) -> [Dot] {
        let (far, near, _) = parts
        let s = screen.scale, sc = Double(s), w = gw * s, h = gh * s
        let bob = shape.bob * amp * -sin(phi)
        let fs = stroke(far, phi - far.lag * amp, amp), ns = stroke(near, phi, amp)
        var nearCover = [[Double]](repeating: [Double](repeating: 0, count: w), count: h)
        for y in 0..<h { for x in 0..<w { nearCover[y][x] = cover(near, screen.near, s, ns, (Double(x) + 0.5) / sc, (Double(y) + 0.5) / sc - bob) } }
        var out: [Dot] = []
        for y in 0..<h {
            for x in 0..<w {
                let cx = (Double(x) + 0.5) / sc, cy = (Double(y) + 0.5) / sc - bob
                let bd = sample(screen.body, s, cx, cy), fv = cover(far, screen.far, s, fs, cx, cy), base = max(bd, fv), nv = nearCover[y][x]
                var d: Double
                if ns.front {
                    // In front of the body: a lighter tone over it, and a thin gap round it.
                    var ring = 0.0
                    for j in -s...s where y + j >= 0 && y + j < h {
                        for i in -s...s where x + i >= 0 && x + i < w { ring = max(ring, nearCover[y + j][x + i]) }
                    }
                    d = nv > 0.3 ? nv * (bd > 0.25 ? 0.62 : 0.9) : ring > 0.45 ? base * 0.12 : max(base, nv)
                } else {
                    d = bd > 0.25 ? bd : max(base, nv) // behind: the body hides it
                }
                guard d > 0.05 else { continue }
                let part: Part = ns.front && nv > 0.3 ? .near : bd > 0.25 ? .body : nv >= fv && nv > 0.05 ? .near : fv > bd ? .far : .body
                out.append(Dot(x: CGFloat(cx), y: CGFloat(cy + bob), r: CGFloat(min(0.58, 0.58 * d.squareRoot()) / sc), part: part))
            }
        }
        return out
    }

    // MARK: voice

    /// Turns the voice into a stroke: talking beats the full stroke, faster
    /// as it gets louder; quiet hovers; and a stop finishes the stroke and lands on the icon pose.
    struct Driver {
        /// `flying`: the recording bird, which is always in the air: a slow, steady
        /// flap, faster as the voice gets louder.
        enum Mode { case idle, listening, transcribing, flying }

        private(set) var phi = 0.0, amp = 0.0
        private var env = 0.0, hz = 0.0, kick = 0.0, previous = Mode.idle
        /// On the icon pose with nothing to do.
        private(set) var resting = true

        /// Advances `dt` seconds with the voice at `level` (0...1, as the meter shows it).
        mutating func step(_ dt: Double, level: Double, mode: Mode) {
            env += (level - env) * (level > env ? 1 - exp(-dt / 0.045) : 1 - exp(-dt / 0.32))
            if mode == .listening && previous != .listening { kick = 1 } // the hotkey: one full stroke
            previous = mode
            var tAmp = 0.0, tHz = 0.0
            switch mode {
            case .listening:
                let v = max(0, (env - 0.06) / 0.94)
                // Talking: always the full stroke; louder is only faster.
                if v > 0 { tAmp = 0.7; tHz = 1.1 + 1.3 * v } else { tAmp = 0.16; tHz = 0.7 }
                tAmp = max(tAmp, kick * 0.7); tHz = max(tHz, kick * 1.6)
            case .transcribing: tAmp = 0.22; tHz = 1.0
            case .flying:
                tAmp = 0.6; tHz = 0.85 + 0.9 * max(0, (env - 0.06) / 0.94)
            case .idle: break
            }
            let k = 1 - exp(-dt / 0.12)
            // A stroke keeps its size to the end: a new size starts with the next beat,
            // so a stop or a change of voice never cuts a flap short.
            if resting && tAmp > 0 { amp = tAmp }
            hz += (tHz - hz) * k
            if tAmp == 0 {
                guard !resting else { return }
                let next = phi + 2 * .pi * max(hz, 1.1) * dt
                if next >= 2 * .pi { phi = 0; amp = 0; resting = true } else { phi = next }
            } else {
                resting = false
                // A beat held at the bottom and the top of the stroke, about a frame longer.
                func near(_ c: Double) -> Double { exp(-pow((phi - c) / 0.6, 2)) }
                let dwell = 1 - 0.55 * near(.pi) - 0.5 * (near(0) + near(2 * .pi))
                phi += 2 * .pi * hz * dwell * dt
                if phi >= 2 * .pi { phi -= 2 * .pi; kick = 0; amp = tAmp }
            }
        }

        /// The stroke size to draw: never quite zero mid-stroke, zero at rest.
        var shownAmp: Double { resting ? 0 : max(amp, 0.12) }
    }
}
