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

    /// A wave through the body: the coral flush at the stop, or the ice waves while it decodes.
    struct Wave: Equatable {
        enum Kind { case flush, decode }
        let kind: Kind
        /// Seconds since this wave set out.
        let age: Double
    }

    /// Seconds a unit of `arrival` takes: the flush is a click, about 0.3 s to the
    /// wingtips; a decode wave about 0.4 s, so one runs in an ordinary 0.4-0.8 s decode.
    static let flushPace = 0.24, decodePace = 0.32
    /// A decode wave sets out this often, and the first this long after the stop.
    static let decodePeriod = 0.5, decodeDelay = 0.15
    /// How long the flush shows at all.
    static let flushSeconds = 0.6

    /// The waves showing `elapsed` seconds after the stop: the flush, then decode
    /// waves, one after another, while it transcribes.
    static func waves(sinceStop elapsed: Double, decoding: Bool) -> [Wave] {
        var out: [Wave] = []
        if elapsed < flushSeconds { out.append(Wave(kind: .flush, age: elapsed)) }
        if decoding, elapsed >= decodeDelay {
            out.append(Wave(kind: .decode, age: (elapsed - decodeDelay).truncatingRemainder(dividingBy: decodePeriod)))
        }
        return out
    }

    /// How brightly a dot reached at `arrival` shows in `wave`: 0 (not lit), or
    /// 1, 2 or 3, brightest first. It lights as the wave reaches it, then lets go;
    /// the flush fades as it travels out.
    static func band(arrival: Double, wave: Wave) -> Int {
        let pace = wave.kind == .flush ? flushPace : decodePace
        // The flush starts with the heart already lit: the stop is a click.
        let age = wave.age / pace - arrival + (wave.kind == .flush ? 0.12 : 0)
        guard age >= 0 else { return 0 }
        let life = wave.kind == .flush ? 0.34 : 0.22
        var v = age < 0.08 ? 0.4 + 0.6 * age / 0.08 : exp(-(age - 0.08) / life)
        if wave.kind == .flush { v *= 1 - 0.45 * min(1, arrival / 1.4) }
        return v > 0.62 ? 1 : v > 0.32 ? 2 : v > 0.1 ? 3 : 0
    }

    // MARK: heart

    /// How much the heart's dots grow `t` seconds into a take with the voice at
    /// `level` (0...1): a lub-dub, a little bigger when you talk.
    static func heartGrow(_ t: Double, level: Double) -> Double {
        let u = t.truncatingRemainder(dividingBy: 0.86) / 0.86
        func g(_ c: Double) -> Double { exp(-pow((u - c) / 0.06, 2)) }
        return 1 + 0.16 * (g(0) + g(1) + 0.6 * g(0.22)) + 0.05 * (min(1, max(0, level)) * 3).rounded()
    }

    // MARK: flight

    /// Where the bird flies, in screen points (y up), its centre `pos`. It wanders
    /// its zone; when the pointer comes into or near the zone it swoops round to it and
    /// holds its beak by it for a couple of seconds, following as it moves, then goes
    /// back to wandering and keeps clear of the pointer for a few seconds. When the pointer comes onto it (not when it drifts under a pointer that
    /// is sitting still) it holds still, so it can be tapped or scrolled.
    struct Hover {
        var pos: CGPoint
        var vel = CGVector.zero
        /// 1 facing right (as drawn), -1 facing left.
        var face: CGFloat = 1
        /// When the current visit to the pointer began, and when the beak got there.
        private(set) var visitStart: Double?
        private(set) var arrivedAt: Double?
        /// No visits before this, and it keeps clear of the pointer till then.
        private(set) var calmUntil: Double = 0
        /// Holding still because the pointer is on it.
        private(set) var holding = false
        private var lastPointer: CGPoint?

        /// The pointer counts as near anywhere in the zone, or this far out from it.
        static let notice: CGFloat = 90
        /// A visit lasts this long once the beak is there, and no longer than `visitMost` all told.
        static let fill = 2.5, visitMost = 5.0
        /// After a visit the pointer is left alone this long.
        static let calm = 3.0
        /// Which way it swoops in to the pointer: it comes round on a curve, not straight.
        private var swoop: CGFloat = 1

        /// Its tilt in degrees, nose down positive: it leans into its flight and lifts
        /// its nose to climb.
        var tilt: CGFloat { min(14, max(-14, vel.dx * face * 0.06 - vel.dy * 0.03)) }

        /// `pointer`: where it is as the bird appears; a pointer that is already there
        /// and stays still does not hold it.
        init(pos: CGPoint, pointer: CGPoint? = nil) { self.pos = pos; lastPointer = pointer }

        var visiting: Bool { visitStart != nil }

        /// The bird's body, without the beak's or the wings' reach: the part that holds it still.
        static func body(_ pos: CGPoint, box: CGSize) -> CGRect {
            CGRect(x: pos.x - box.width * 0.28, y: pos.y - box.height / 2, width: box.width * 0.56, height: box.height)
        }

        /// `pointer`: where it is, nil off screen. `onPill`: it is on the pill shown above
        /// the bird, which counts as on the bird. `beak`: the beak tip from the centre,
        /// facing right. `box`: the bird's box; `footprint`: all it shows, clock
        /// included, kept in the zone. `room`: the screen's visible frame, to face the
        /// side with more of it.
        mutating func step(_ dt: Double, t: Double, zone: CGRect, room: CGRect, pointer: CGPoint?, onPill: Bool = false,
                           beak: CGVector, box: CGSize, footprint: CGSize) {
            let inner = zone.insetBy(dx: min(zone.width / 2, footprint.width / 2), dy: min(zone.height / 2, footprint.height / 2))
            func clamp(_ p: CGPoint) -> CGPoint {
                CGPoint(x: min(inner.maxX, max(inner.minX, p.x)), y: min(inner.maxY, max(inner.minY, p.y)))
            }
            let moved: Bool
            if let p = pointer { moved = lastPointer.map { hypot(p.x - $0.x, p.y - $0.y) > 0.5 } ?? true } else { moved = false }
            lastPointer = pointer
            let onBody = pointer.map { Hover.body(pos, box: box).contains($0) } ?? false
            if onPill || (onBody && (holding || moved)) { holding = true } else if !onBody { holding = false }

            var target = CGPoint(x: zone.midX + 0.3 * inner.width * CGFloat(sin(t * 2 * .pi / 9.5)),
                                 y: zone.midY + 0.35 * inner.height * CGFloat(sin(t * 2 * .pi / 6.1)))
            var pull = 3.2, damping = 0.8
            // Wandering, it faces the side of the screen with more room, so it never faces
            // the wall; held under the pointer it keeps the way it faces.
            if !holding && visitStart == nil {
                if pos.x > room.midX + 40 { face = -1 } else if pos.x < room.midX - 40 { face = 1 }
            }

            if let p = pointer, !holding {
                let near = zone.insetBy(dx: -Hover.notice, dy: -Hover.notice).contains(p)
                if visitStart == nil, near, t >= calmUntil {
                    visitStart = t; arrivedAt = nil
                    swoop = p.y >= pos.y ? 1 : -1
                }
                if let start = visitStart {
                    let done = (arrivedAt.map { t - $0 > Hover.fill } ?? false) || t - start > Hover.visitMost || !near
                    if done {
                        visitStart = nil; arrivedAt = nil; calmUntil = t + Hover.calm
                    } else {
                        if p.x > pos.x + 12 { face = 1 } else if p.x < pos.x - 12 { face = -1 }
                        target = CGPoint(x: p.x - beak.dx * face - 3 * face, y: p.y - beak.dy)
                        pull = 6
                        let dx = target.x - pos.x, dy = target.y - pos.y, d = hypot(dx, dy)
                        if arrivedAt == nil, d < 6 { arrivedAt = t }
                        if d > 1 {
                            // Swoops round to it: aims off to one side, less as it closes in.
                            let off = min(d, 140) * 0.45 * swoop
                            target.x += -dy / d * off
                            target.y += dx / d * off
                        }
                    }
                }
                // Had its fill: wanders on, but not under the pointer.
                if visitStart == nil, t < calmUntil, hypot(target.x - p.x, target.y - p.y) < 110 {
                    target.x = p.x + (target.x >= p.x ? 1 : -1) * 110
                    if clamp(target).x == clamp(p).x { target.x = p.x - (target.x - p.x) }
                }
            } else if visitStart != nil {
                visitStart = nil; arrivedAt = nil; calmUntil = t + Hover.calm
            }
            if holding {
                target = pos
                pull = 12
                damping = 1
            }
            target = clamp(target)
            let k = pull, h = CGFloat(min(dt, 0.1))
            // A little under-damped: it overshoots and comes round, as a bird does.
            vel.dx += CGFloat(k * k) * (target.x - pos.x) * h - CGFloat(2 * k * damping) * vel.dx * h
            vel.dy += CGFloat(k * k) * (target.y - pos.y) * h - CGFloat(2 * k * damping) * vel.dy * h
            pos.x += vel.dx * h
            pos.y += vel.dy * h
            pos = clamp(pos)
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
