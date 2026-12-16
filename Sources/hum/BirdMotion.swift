import Foundation

/// How the recording bird moves and lights up, apart from AppKit so it is
/// table-tested: when the stop's flush and the decode's waves reach each dot,
/// how the heart beats, and where the bird flies. Prototyped on the design
/// canvas ("Recording bird · pops up instead of the pill").
enum BirdMotion {
    // MARK: waves

    /// When a wave from the heart reaches dot `d`, in the wave's own time (the
    /// wingtips at about 1.3). It runs through the body to the head first; it has
    /// to reach a shoulder before it goes down a wing, and slows toward the tip,
    /// so the wingtips light last. Uneven lobes and a little grain keep it from
    /// reading as a flat ring. `bob`: how far the body has risen, in dots.
    static func arrival(_ d: BirdFlight.Dot, bob: Double) -> Double {
        let hx = Double(BirdDots.heart.x), hy = Double(BirdDots.heart.y) + bob
        let x = Double(d.x), y = Double(d.y)
        func lobes(_ a: Double) -> Double { 0.5 * sin(3 * a + 1.3) + 0.3 * sin(5 * a + 4.1) + 0.2 * sin(7 * a + 0.4) }
        func core(_ px: Double, _ py: Double) -> Double { hypot(px - hx, py - hy) / 15 * (1 + 0.3 * lobes(atan2(py - hy, px - hx))) }
        let g = grain(x, y)
        switch d.part {
        case .near, .far:
            let sx = d.part == .near ? 16.4 : 15.2, sy = (d.part == .near ? 10.6 : 12.4) + bob
            let along = min(1, hypot(x - sx, y - sy) / 17)
            return core(sx, sy) + (d.part == .far ? 0.1 : 0.05) + 0.95 * pow(along, 1.35) * (1 + 0.25 * lobes(atan2(y - sy, x - sx) * 2)) + 0.05 * g
        case .body, .beak:
            return core(x, y) + 0.05 * g
        }
    }

    /// A repeatable -0.5..<0.5 for the quarter-dot cell under (x, y).
    static func grain(_ x: Double, _ y: Double) -> Double {
        let gx = Int32(truncatingIfNeeded: Int((x * 4).rounded(.down))), gy = Int32(truncatingIfNeeded: Int((y * 4).rounded(.down)))
        var h = gx &* 374761393 &+ gy &* 668265263
        h = (h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 13)) &* 1274126177
        let u = UInt32(bitPattern: h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 16))
        return Double(u) / 4294967296 - 0.5
    }

    /// A coral flush out through the body, from the heart: one as the take starts and
    /// one as it stops.
    struct Wave: Equatable {
        /// Seconds since it set out.
        let age: Double
    }

    /// Seconds a unit of `arrival` takes: about half a second to the wingtips, slow
    /// enough to see it crawl out unevenly (the lobes), quick enough to finish as short
    /// takes land.
    static let flushPace = 0.38
    /// How long a flush shows at all.
    static let flushSeconds = 0.95

    /// The flush showing `sinceStop` seconds after the stop (nil: not stopped).
    static func waves(sinceStop: Double?) -> [Wave] {
        sinceStop.flatMap { $0 >= 0 && $0 < flushSeconds ? [Wave(age: $0)] : nil } ?? []
    }

    /// How far the heart has grown in, `t` seconds after the bird appears: none at
    /// first, then one dot at its centre, growing out to the full heart.
    static func heartReveal(_ t: Double) -> Double {
        // Not until the bird is fully in; then one dot at its centre for a frame or two,
        // then out in a burst.
        guard t > openBeat else { return 0 }
        guard t > openBeat + firstDot else { return 0.01 }
        let a = min(1, (t - openBeat - firstDot) / 0.12)
        return max(0.01, 1 - pow(1 - a, 2))
    }
    /// How long the heart shows as its single centre dot before it bursts out.
    static let firstDot = 0.05
    /// When the heart bursts out: once the bird has faded in.
    static let openBeat = 0.15

    /// How brightly a dot reached at `arrival` shows in `wave`: 0 (not lit), or
    /// 1, 2 or 3, brightest first. It lights as the wave reaches it, then lets go;
    /// the flush fades as it travels out.
    static func band(arrival: Double, wave: Wave) -> Int {
        // It starts with the heart already lit: a click.
        let age = wave.age / flushPace - arrival + 0.12
        guard age >= 0 else { return 0 }
        var v = age < 0.08 ? 0.4 + 0.6 * age / 0.08 : exp(-(age - 0.08) / 0.34)
        v *= 1 - 0.45 * min(1, arrival / 1.4)
        return v > 0.62 ? 1 : v > 0.32 ? 2 : v > 0.1 ? 3 : 0
    }

    // MARK: heart

    /// How much the heart's dots grow `t` seconds into a take with the voice at
    /// `level` (0...1): a lub-dub, a little bigger when you talk.
    /// `phi`: the wingbeat's phase. After the first beat the lub-dub comes once a
    /// wingbeat, quick, while the near wing is swept back off the heart, so it is never
    /// hidden under the wing: in the wingbeat's last stretch, between the wing spread
    /// back (1.6 pi) and the top.
    static func heartGrow(_ t: Double, level: Double, phi: Double) -> Double {
        // The first beat, as it bursts out: it swells past its size and settles back.
        let first = 0.4 * exp(-pow((t - openBeat - 0.15) / 0.09, 2))
        let voice = 0.05 * (min(1, max(0, level)) * 3).rounded()
        guard t > openBeat + 0.45 else { return 1 + first + voice }
        let u = (phi / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        func g(_ c: Double, _ w: Double) -> Double { exp(-pow((u - c) / w, 2)) }
        return 1 + first + 0.3 * (g(lub, 0.035) + 0.6 * g(dub, 0.03)) + voice
    }
    /// Where in the wingbeat (0 top, 1 the next top) the lub and the dub land: both while
    /// the heart is in the open.
    static let lub = 0.84, dub = 0.94

    // MARK: flight

    /// Where the bird is, in screen points (y up), its centre `pos`. It stays in one
    /// spot, `home`. When the pointer comes near it leans toward it a few points, as
    /// aim assist does, and settles back when it goes: no flights, no jumps. When the
    /// pointer comes onto it (not when it sits still where the bird appeared) it
    /// holds still, so it can be tapped or scrolled.
    struct Hover {
        var home: CGPoint
        var pos: CGPoint
        var vel = CGVector.zero
        /// 1 facing right (as drawn), -1 facing left: set when it appears, kept for the take.
        var face: CGFloat = 1
        /// Holding still because the pointer is on it.
        private(set) var holding = false
        private var lastPointer: CGPoint?

        /// The pointer draws it within this of its body's edge.
        static let reach: CGFloat = 70
        /// It leans this share of the way toward the pointer, and never more than `most` points.
        static let pullShare: CGFloat = 0.15, most: CGFloat = 12

        /// `pointer`: where it is as the bird appears; a pointer that is already there
        /// and stays still does not hold it.
        init(home: CGPoint, pointer: CGPoint? = nil) { self.home = home; pos = home; lastPointer = pointer }

        /// The bird's body, without the beak's or the wings' reach: the part that holds it still.
        static func body(_ pos: CGPoint, box: CGSize) -> CGRect {
            CGRect(x: pos.x - box.width * 0.28, y: pos.y - box.height / 2, width: box.width * 0.56, height: box.height)
        }

        /// Where it leans to with the pointer at `p`: toward it, a little, if it is near.
        static func lean(home: CGPoint, pointer p: CGPoint?, box: CGSize) -> CGPoint {
            guard let p else { return home }
            let area = body(home, box: box).insetBy(dx: -reach, dy: -reach)
            guard area.contains(p) else { return home }
            let dx = (p.x - home.x) * pullShare, dy = (p.y - home.y) * pullShare, d = hypot(dx, dy)
            let k = d > most ? most / d : 1
            return CGPoint(x: home.x + dx * k, y: home.y + dy * k)
        }

        /// Its tilt in degrees, nose down positive: a slow sway, and a lean into any drift.
        func tilt(_ t: Double) -> CGFloat {
            min(6, max(-6, 2.5 * CGFloat(sin(t * 2 * .pi / 2.3)) + vel.dx * face * 0.08 - vel.dy * 0.04))
        }

        /// `onPill`: the pointer is on the pill shown above the bird, which counts as on it.
        mutating func step(_ dt: Double, pointer: CGPoint?, onPill: Bool = false, box: CGSize) {
            let moved: Bool
            if let p = pointer { moved = lastPointer.map { hypot(p.x - $0.x, p.y - $0.y) > 0.5 } ?? true } else { moved = false }
            lastPointer = pointer
            let onBody = pointer.map { Hover.body(pos, box: box).contains($0) } ?? false
            // Holding needs the pointer moved onto it (or onto the waveform above it): a
            // pointer that was already there as it appeared does not count.
            if (onPill || onBody) && (holding || moved) { holding = true } else if !onBody && !onPill { holding = false }
            let target = holding ? pos : Hover.lean(home: home, pointer: pointer, box: box)
            // A soft, critically damped spring: it eases over and back, never overshoots.
            let k = 5.0, h = CGFloat(min(dt, 0.1))
            vel.dx += CGFloat(k * k) * (target.x - pos.x) * h - CGFloat(2 * k) * vel.dx * h
            vel.dy += CGFloat(k * k) * (target.y - pos.y) * h - CGFloat(2 * k) * vel.dy * h
            pos.x += vel.dx * h
            pos.y += vel.dy * h
        }
    }

    /// The zone the bird flies in: `width` by `height` about `centre`, kept on `screen`.
    static func zone(centre: CGPoint, size: CGSize, screen: CGRect) -> CGRect {
        var r = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
        r.origin.x = min(max(r.minX, screen.minX), screen.maxX - r.width)
        r.origin.y = min(max(r.minY, screen.minY), screen.maxY - r.height)
        return r
    }

    /// The take's time as the bird shows it under itself.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
