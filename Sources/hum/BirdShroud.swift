import AppKit

/// A soft, grainy cloud behind the recording bird, its waveform and its time, only
/// where what is under them fights the bird's ink (prototyped in
/// docs/prototypes/gaz-veil.html, "Gaz backdrop veil"). Over a clean backdrop it is
/// not there at all.
///
/// Its colour is the ground under the bird: the darkest of it under white ink, the
/// lightest under black, pushed toward black or white only as far as needed. Each part
/// (body, waveform, time) has its own lobe, as big and dense as what is under that
/// part needs; a lobe gathers over about a second and a half as the need changes.
/// The outline is evolving noise warped by itself, with darker patches and holes that
/// open and close; the grain steps only when the bird's wings change pose. It grows
/// from its core as the take starts and leaves from its rim as the text lands.
///
/// Drawn at one pixel a point off the main thread, on the bird's own frames; nothing
/// is drawn, and its window is out, while no lobe is wanted. Needs
/// `birdMatchesBackground` and Screen Recording: without a look it has nothing to go by.
final class BirdShroud {
    /// The window, in points, and where the bird's body centre sits in it from its top
    /// left, facing right with its waveform under it.
    static let size = CGSize(width: 200, height: 210)
    static let centre = CGPoint(x: 97.5, y: 81.9)
    /// Chosen on the prototype: noise time a second, grain, most alpha, seconds to grow
    /// in and to leave, and the easing time constants of the lobes and the colour.
    static let evolve: Float = 0.2, grain: Float = 0.55, opacity: Float = 0.96
    static let appear = 0.9, disappear = 0.7, gather = 1.4, tint = 0.6
    /// Cells of the field, in points.
    static let cell: CGFloat = 4
    /// The field's cells across and down for a window `size`, with one spare each way.
    static func grid(_ size: CGSize) -> (w: Int, h: Int) {
        (Int((size.width / cell).rounded(.up)) + 2, Int((size.height / cell).rounded(.up)) + 2)
    }

    /// Where the cloud goes and what it covers, in screen points (y up), for the bird
    /// resting with its body centre at `home`.
    struct Spot: Equatable {
        var frame: CGRect
        var body: CGRect, wave: CGRect, time: CGRect
        var face: CGFloat
        /// Its waveform is the rewind panel: the cloud grows over all of it, words and time.
        var rewind = false
        /// `p` (screen points) in the window, from its top left, y down.
        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y) }
    }

    /// The spot for a bird resting at `home` facing `face`, its bars at `wave` and its
    /// time at `line` (nil: where the time would show). Mid-rewind, `rewind` is the
    /// panel's frame: the window grows to take it in, with room for the cloud to thin out.
    static func spot(home: CGPoint, face: CGFloat, wave: CGRect, line: CGRect?, room: CGRect, rewind: CGRect? = nil) -> Spot {
        let wave = rewind ?? wave
        let below = wave.midY < home.y
        // Mirrored across when it faces left, and up and down when its waveform is over it.
        let x = face >= 0 ? home.x - centre.x : home.x - (size.width - centre.x)
        let top = below ? home.y + centre.y : home.y + (size.height - centre.y)
        let frame = CGRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
        let b = RecordingBird.box
        let body = CGRect(x: home.x - b.width / 2, y: home.y - b.height / 2, width: b.width, height: b.height).insetBy(dx: -1, dy: -3)
        let time: CGRect
        if let line { time = line.insetBy(dx: -2, dy: -2) } else {
            let s = NSSize(width: 34, height: 18)
            time = CGRect(origin: Indicator.birdLineOrigin(size: s, home: home, face: face, visible: room), size: s).insetBy(dx: -2, dy: -2)
        }
        guard let rewind else {
            return Spot(frame: frame, body: body, wave: wave.insetBy(dx: -PillStyle.rightInset, dy: -2), time: time, face: face)
        }
        // Room past the panel for the cloud to soften out: the map's blur, its ragged edge and warp.
        let reach = rewind.insetBy(dx: -rewindMargin, dy: -rewindMargin)
        let all = frame.union(reach.insetBy(dx: -36, dy: -36)).integral
        return Spot(frame: all, body: body, wave: reach, time: time, face: face, rewind: true)
    }

    /// Mid-rewind: points round the panel its map reaches.
    static let rewindMargin: CGFloat = 6

    /// Mid-rewind: where the backdrop under the rewind panel fights the ink, a value
    /// (0...1) a cell of the field's grid over `frame`, softened so it gathers round
    /// words and bars on a busy backdrop and is nothing over a calm one.
    struct Need: Equatable {
        var frame: CGRect
        var w: Int, h: Int
        var v: [Float]
        /// Anything within two cells (8 points) of each cell, for skipping empty ones.
        var near: [Float]

        /// The value at `x`, `y` in points from `frame`'s top left, filled in between cells.
        @inline(__always) func at(_ x: Float, _ y: Float) -> Float {
            let g = Float(BirdShroud.cell), gx = max(0, x / g), gy = max(0, y / g)
            let i = min(w - 2, Int(gx)), j = min(h - 2, Int(gy))
            guard i >= 0, j >= 0 else { return 0 }
            let tx = min(1, gx - Float(i)), ty = min(1, gy - Float(j)), o = j * w + i
            let top = v[o] + (v[o + 1] - v[o]) * tx, bot = v[o + w] + (v[o + w + 1] - v[o + w]) * tx
            return top + (bot - top) * ty
        }
    }

    /// The rewind map for `spot` from a look, for ink that is `white`.
    static func need(_ p: BirdBackdrop.Patch, rewind spot: Spot, white: Bool) -> Need {
        let (w, h) = grid(spot.frame.size), g = cell
        var v = [Float](repeating: 0, count: w * h)
        for j in 0..<h {
            for i in 0..<w {
                let x = spot.frame.minX + CGFloat(i) * g, y = spot.frame.maxY - CGFloat(j) * g
                guard spot.wave.contains(CGPoint(x: x, y: y)) else { continue }
                let c = BirdBackdrop.clash(p, in: CGRect(x: x - g / 2, y: y - g / 2, width: g, height: g), white: white)
                v[j * w + i] = sm(0.05, 0.35, Float(c))
            }
        }
        // Softened twice over two cells each way, then lifted so a word's worth is whole.
        for _ in 0..<2 { v = blur(v, w, h, 2) }
        v = v.map { min(1, $0 * 1.8) }
        var near = v
        for j in 0..<h {
            for i in 0..<w {
                var m: Float = 0
                for b in max(0, j - 2)...min(h - 1, j + 2) { for a in max(0, i - 2)...min(w - 1, i + 2) { m = max(m, v[b * w + a]) } }
                near[j * w + i] = m
            }
        }
        return Need(frame: spot.frame, w: w, h: h, v: v, near: near)
    }

    /// A box blur `r` cells each way, across then down.
    static func blur(_ v: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var a = v, b = v
        for j in 0..<h {
            for i in 0..<w {
                var s: Float = 0
                for k in max(0, i - r)...min(w - 1, i + r) { s += v[j * w + k] }
                a[j * w + i] = s / Float(2 * r + 1)
            }
        }
        for j in 0..<h {
            for i in 0..<w {
                var s: Float = 0
                for k in max(0, j - r)...min(h - 1, j + r) { s += a[k * w + i] }
                b[j * w + i] = s / Float(2 * r + 1)
            }
        }
        return b
    }

    /// How much a part needs the cloud for `clash` (`BirdBackdrop.clash`): it rises
    /// quickly, full by a tenth.
    static func need(_ clash: Double) -> Float { sm(0.01, 0.10, Float(clash)) }

    /// This take's cloud: its proportions, chosen once, and all that eases.
    struct Cloud: Equatable {
        // Per take.
        var ox: Float, oy: Float, angle: Float, lift: Float, tail: Float, wide: Float, low: Float, rag: Float
        /// Body, waveform, time: what each needs and what it has eased to.
        var need = SIMD3<Float>(0, 0, 0), weight = SIMD3<Float>(0, 0, 0)
        /// Colour (0...1 RGB): wanted and shown.
        var colourTo = SIMD3<Float>(0.05, 0.05, 0.05), colour = SIMD3<Float>(0.05, 0.05, 0.05)
        /// Grown in, 0...1, and where it was going from and to, and how far along.
        var reveal: Float = 0, revealFrom: Float = 0, revealTo: Float = 0, revealAge: Double = 0
        /// Noise time; the grain's seed and the pose it was rolled for.
        var z: Float
        var seed: UInt32
        var pose = -1
        var looked = false
        /// The text landed: what it covers and its colour hold as it leaves.
        var landed = false

        init<G: RandomNumberGenerator>(using g: inout G) {
            func r() -> Float { Float.random(in: 0..<1, using: &g) }
            ox = r() * 900; oy = r() * 900
            angle = -(0.5 + r() * 0.4)
            lift = 50 + r() * 16; tail = 30 + r() * 10
            wide = 68 + r() * 14; low = 38 + r() * 8
            rag = 0.15 + r() * 0.25
            z = r() * 200
            seed = UInt32.random(in: 1...UInt32.max, using: &g)
        }

        /// A look: what each part needs and the ground's colour. Nil: could not look, so
        /// nothing is needed. The first look of a take sets them at once and grows it in.
        mutating func look(need n: SIMD3<Float>?, ground: SIMD3<Float>?) {
            guard !landed else { return }
            need = n ?? .zero
            if let ground { colourTo = ground }
            guard !looked, n != nil else { return }
            looked = true
            weight = need
            if let ground { colour = ground }
            show(1)
        }

        /// The text landed: it leaves, and a look that comes after does not bring it back.
        mutating func land() {
            looked = true
            landed = true
            need = weight
            colourTo = colour
            show(0)
        }

        /// Grows in (1) or leaves (0) from wherever it is.
        mutating func show(_ to: Float) {
            guard revealTo != to else { return }
            revealFrom = reveal; revealTo = to; revealAge = 0
        }

        /// A frame of `dt` seconds: the lobes gather, the colour eases, the noise moves on,
        /// and the grain steps if the wings are in a new `pose`. With `still` (Reduce
        /// Motion) it is static: noise and grain hold, and it settles and grows in or
        /// leaves at once.
        mutating func step(_ dt: Double, pose p: Int, still: Bool) {
            let k = still ? 1 : Float(min(1, dt / BirdShroud.gather)), kc = still ? 1 : Float(min(1, dt / BirdShroud.tint))
            weight += (need - weight) * k
            colour += (colourTo - colour) * kc
            // Settled: snapped, so a still cloud is the same cloud and is not drawn again.
            for i in 0..<3 where abs(need[i] - weight[i]) < 0.002 { weight[i] = need[i] }
            let dc = colourTo - colour
            if max(abs(dc.x), abs(dc.y), abs(dc.z)) < 0.002 { colour = colourTo }
            if still {
                reveal = revealTo
            } else {
                z += Float(dt) * BirdShroud.evolve
                if p != pose { pose = p; seed = BirdShroud.mix(seed) }
                if reveal != revealTo {
                    revealAge += dt
                    let up = revealTo > revealFrom
                    let q = Float(min(1, revealAge / (up ? BirdShroud.appear : BirdShroud.disappear)))
                    let e = up ? 1 - (1 - q) * (1 - q) * (1 - q) : q * q * q
                    reveal = q >= 1 ? revealTo : revealFrom + (revealTo - revealFrom) * e
                }
            }
        }

        /// Whether any of it shows: grown in at all and some lobe wanted.
        func visible(time line: Float) -> Bool {
            reveal > 0.001 && max(weight.x, weight.y, weight.z * line) > 0.02
        }
    }

    // MARK: Noise

    /// A new grain seed from the last: well mixed, so the new grain is not the old one
    /// shifted (the pixels step their own sequence from the seed).
    static func mix(_ s: UInt32) -> UInt32 {
        var x = s &+ 0x9E37_79B9
        x = (x ^ (x >> 16)) &* 0x85EB_CA6B
        x = (x ^ (x >> 13)) &* 0xC2B2_AE35
        return (x ^ (x >> 16)) | 1
    }

    /// Value noise in 0...1 at (x, y), from a lattice hashed with `s`.
    @inline(__always) static func vnoise(_ x: Float, _ y: Float, _ s: Int32) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let i = Int32(truncatingIfNeeded: Int(fx)), j = Int32(truncatingIfNeeded: Int(fy))
        let tx = x - fx, ty = y - fy
        let u = tx * tx * (3 - 2 * tx), v = ty * ty * (3 - 2 * ty)
        let a = hash(i, j, s), b = hash(i &+ 1, j, s), c = hash(i, j &+ 1, s), d = hash(i &+ 1, j &+ 1, s)
        return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v
    }

    @inline(__always) static func hash(_ i: Int32, _ j: Int32, _ s: Int32) -> Float {
        var h = i &* 374761393 &+ j &* 668265263 &+ s &* 1442695041
        h = (h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 13)) &* 1274126177
        let u = UInt32(bitPattern: h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 16))
        return Float(u >> 8) / 16777216
    }

    /// Noise that changes in place over `z` (time), blending two lattices.
    @inline(__always) static func n3(_ x: Float, _ y: Float, _ z: Float, _ s: Int32) -> Float {
        let k = z.rounded(.down), f = z - k, u = f * f * (3 - 2 * f)
        let ks = Int32(truncatingIfNeeded: Int(k)) &* 97
        let a = vnoise(x, y, s &+ ks), b = vnoise(x, y, s &+ ks &+ 97)
        return a + (b - a) * u
    }

    @inline(__always) static func fbm3(_ x: Float, _ y: Float, _ z: Float, _ s: Int32) -> Float {
        0.55 * n3(x, y, z, s) + 0.3 * n3(x * 2.1, y * 2.1, z * 1.3 + 0.5, s &+ 7) + 0.15 * n3(x * 4.3, y * 4.3, z * 1.7 + 0.25, s &+ 13)
    }

    static func fbm(_ x: Float, _ y: Float, _ s: Int32) -> Float {
        0.55 * vnoise(x, y, s) + 0.3 * vnoise(x * 2.1, y * 2.1, s &+ 7) + 0.15 * vnoise(x * 4.3, y * 4.3, s &+ 13)
    }

    @inline(__always) static func sm(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // MARK: Field

    /// The cloud's alpha (0...1) on its grid of `cell` points (`grid(s.frame.size)`),
    /// for `c` at `s`, the time's lobe scaled by `line` (how far the time shows).
    /// Mid-rewind the waveform's part follows `map` (nothing without one).
    static func field(_ c: Cloud, _ s: Spot, line: Float, map: Need? = nil) -> [Float] {
        let (w, h) = grid(s.frame.size), g = Float(cell)
        let fw = Float(s.frame.width), fh = Float(s.frame.height)
        var out = [Float](repeating: 0, count: w * h)
        let wb = c.weight.x, wv = c.weight.y, wc = c.weight.z * line
        let f = Float(s.face >= 0 ? 1 : -1)
        let b = s.local(CGPoint(x: s.body.midX, y: s.body.midY)), v = s.local(CGPoint(x: s.wave.midX, y: s.wave.midY))
        let t = s.local(CGPoint(x: s.time.midX, y: s.time.midY))
        let bx = Float(b.x), by = Float(b.y), vx = Float(v.x), vy = Float(v.y)
        let dir: Float = vy > by ? 1 : -1
        let sA = 0.78 + 0.32 * wv, sB = 0.62 + 0.45 * wb, sC = 0.35 + 0.75 * wc
        // The lobes, each settling a little toward its part as its need rises.
        let ax = vx, ay = s.rewind ? vy : vy - dir * (11 - 8 * wv)
        let cbx = bx + 2.5 * f, cby = by + 2.1 + dir * 6 * wv - 4 * wb
        let cx = Float(t.x), cy = Float(t.y)
        // Mid-rewind the waveform's part follows the rewind map; else an ellipse of this
        // take's proportions, kept close over and under the bars.
        let box = s.rewind
        let rAx = c.wide * sA, rAy = c.low * 0.72 * sA
        // The map's frame against the window's, in points.
        let mdx = Float((map?.frame.minX ?? 0) - s.frame.minX), mdy = Float(s.frame.maxY - (map?.frame.maxY ?? 0))
        let rBf = c.lift * sB, rBb = c.tail * sB, rBs = 36 * sB
        let rCx = max(24, Float(s.time.width) / 2 + 12) * sC, rCy = 15 * sC
        let lx = cos(c.angle) * f, ly = sin(c.angle)
        let kA = min(1, wv * 1.3), kB = min(1, wb * 1.3), kC = min(1, wc * 1.3)
        let z = c.z, rv = c.reveal
        // The texture drifts a little toward what needs it.
        let shift = dir * (-12 * wv + 8 * wb)
        // How far the warp can move a point (noise is 0...1, so ±25 pt each way).
        let reach: Float = 36
        for j in 0..<h {
            for i in 0..<w {
                let o = j * w + i
                let ox = Float(i) * g, oy = Float(j) * g
                // The window's own edge: an ellipse round the bird, a soft box mid-rewind.
                let win: Float
                if box {
                    win = sm(0, 16, min(ox, fw - ox)) * sm(0, 16, min(oy, fh - oy))
                } else {
                    let ex = (ox - fw / 2) / (fw / 2), ey = (oy - fh / 2) / (fh / 2)
                    win = 1 - sm(0.72, 0.98, (ex * ex + ey * ey).squareRoot())
                }
                if win <= 0 { continue }
                let rag = (fbm(ox / 40 + c.ox, oy / 40 + c.oy, 31) - 0.5) * c.rag
                // Out of every wanted lobe's reach whatever the warp: nothing here.
                func far(_ dx: Float, _ dy: Float, _ r: Float, _ k: Float) -> Bool {
                    k <= 0 || ((dx * dx + dy * dy).squareRoot() - reach) / r + rag - 0.2 >= 1.05
                }
                // The map's warp is under 8 points, and `near` reaches 8.
                var farA = true
                if box {
                    if let map, kA > 0 {
                        let mi = Int(((ox - mdx) / g).rounded()), mj = Int(((oy - mdy) / g).rounded())
                        farA = mi < 0 || mj < 0 || mi >= map.w || mj >= map.h || map.near[mj * map.w + mi] <= 0
                    }
                } else {
                    farA = far(ox - ax, oy - ay, max(rAx, rAy), kA)
                }
                if farA && far(ox - cbx, oy - cby, max(rBf, rBb, rBs), kB)
                    && far(ox - cx, oy - cy, max(rCx, rCy), kC) { continue }
                let px = ox + c.ox, py = oy + c.oy + shift
                // Noise warped by itself twice: each part turns and stretches on its own.
                let qx = fbm3(px / 42, py / 42, z, 3), qy = fbm3(px / 42 + 5.2, py / 42 + 1.3, z, 5)
                let wx = fbm3(px / 30 + 1.7 * qx, py / 30 + 1.7 * qy, z * 1.3, 7)
                let wy = fbm3(px / 30 + 1.7 * qx + 8.3, py / 30 + 1.7 * qy + 2.8, z * 1.3, 11)
                let wdx = (wx - 0.5) * 50, wdy = (wy - 0.5) * 50
                let dA: Float
                if box {
                    // As a distance: whole under 0.45 where the map is full, gone where it is empty.
                    let m = map?.at(ox - mdx + wdx * 0.3, oy - mdy + wdy * 0.3) ?? 0
                    dA = 1.1 - 0.7 * m + rag * 0.5
                } else {
                    let ax0 = (ox - ax + wdx) / rAx, ay0 = (oy - ay + wdy) / rAy
                    dA = (ax0 * ax0 + ay0 * ay0).squareRoot() + rag
                }
                let rx = ox - cbx + wdx, ry = oy - cby + wdy
                let along = rx * lx + ry * ly, across = -rx * ly + ry * lx
                let bf = along / (along > 0 ? rBf : rBb), bs = across / rBs
                let dB = (bf * bf + bs * bs).squareRoot() + rag
                let cx0 = (ox - cx + wdx * 0.6) / rCx, cy0 = (oy - cy + wdy * 0.6) / rCy
                let dC = (cx0 * cx0 + cy0 * cy0).squareRoot() + rag
                let cloud = fbm3(px / 18 + 2 * wx, py / 16 + 2 * wy, z * 1.5, 9), cl = (cloud - 0.5) * 0.4
                let lA = (1 - sm(0.45, 1.05, dA + cl)) * kA
                let lB = (1 - sm(0.45, 1.05, dB + cl)) * kB
                let lC = (1 - sm(0.45, 1.05, dC + cl)) * kC
                var a = 1 - (1 - lA) * (1 - lB) * (1 - lC)
                if a <= 0 { continue }
                // Grows from the core out, leaves from the rim in.
                if rv < 1 { a *= 1 - sm(rv * 1.35 - 0.35, rv * 1.35, min(dA, dB, dC) + (cloud - 0.5) * 0.35) }
                // Darker patches that form and fade, and holes that open and close in the thin
                // parts; over the rewind panel's words it stays whole, only lighter in places.
                let inBox = box ? lA : 0
                a *= 0.68 + 0.32 * fbm3(px / 11 + 2 * qx, py / 10 + 2 * qy, z * 1.8, 13) * (1 - 0.5 * inBox) + 0.16 * inBox
                a = max(a * sm(0.3, 0.52, fbm3(px / 13, py / 13, z * 1.2, 17) + a * 0.55), a * inBox * 0.9)
                out[o] = a * win
            }
        }
        return out
    }

    /// The field filled in to a pixel a point, with grain, as premultiplied RGBA, top row
    /// first. The grain is the same for a seed wherever the cloud is, and none shows
    /// where the cloud is not.
    /// `scale`: pixels a point, the screen's, so the grain is a device pixel as on the prototype.
    static func pixels(_ field: [Float], _ c: Cloud, size: CGSize, scale: Int = 1) -> [UInt8] {
        let w = Int(size.width) * scale, h = Int(size.height) * scale, gw = grid(size).w, g = Float(cell) * Float(scale)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let col = c.colour * 255
        var s = c.seed
        out.withUnsafeMutableBufferPointer { px in
            field.withUnsafeBufferPointer { fd in
                for y in 0..<h {
                    let gy = Float(y) / g, j = Int(gy), ty = gy - Float(j)
                    let r0 = j * gw, r1 = r0 + gw
                    for x in 0..<w {
                        s = s &* 1664525 &+ 1013904223
                        let gx = Float(x) / g, i = Int(gx), tx = gx - Float(i)
                        let top = fd[r0 + i] + (fd[r0 + i + 1] - fd[r0 + i]) * tx
                        let bot = fd[r1 + i] + (fd[r1 + i + 1] - fd[r1 + i]) * tx
                        let a = top + (bot - top) * ty
                        if a <= 0.0005 { continue }
                        let r = Float(s >> 8) / 16777216 - 0.5
                        let gr = (0.06 + 0.5 * a * (1 - a)) * sm(0, 0.1, a) * grain
                        let al = min(1, max(0, a + r * 2 * gr)) * opacity
                        let o = (y * w + x) * 4
                        px[o] = UInt8(col.x * al); px[o + 1] = UInt8(col.y * al); px[o + 2] = UInt8(col.z * al)
                        px[o + 3] = UInt8(al * 255)
                    }
                }
            }
        }
        return out
    }

    // MARK: Window

    let panel: NSPanel
    private let layer = CALayer()
    private var cloud: Cloud
    private let queue = DispatchQueue(label: "hum.shroud", qos: .userInitiated)
    /// A render under way; counts takes and leaves, so a late one is dropped.
    private var drawing = false
    private var token = 0
    /// What was drawn last, so a still cloud is not drawn again.
    private var drawn: (Cloud, Spot, Float, Int, Int)?
    /// Mid-rewind: the map shown, eased toward the one last looked at, and a count of its
    /// changes for `drawn`.
    private var map: Need?, mapTo: Need?, mapCount = 0
    private var leaving = false
    /// How far the time shows, eased.
    private var line: Float = 0
    /// Timing, logged as it goes: frames, total ms, worst ms, skipped while one was under way.
    private var stats = (frames: 0, ms: 0.0, worst: 0.0, skipped: 0)

    init() {
        var g = SystemRandomNumberGenerator()
        cloud = Cloud(using: &g)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: BirdShroud.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Under the bird, its waveform and its time, whichever of them came forward last.
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: BirdShroud.size))
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .never
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.contentsGravity = .resize
        // A pixel a point, scaled up square: on Retina the grain is coarse, as chosen.
        layer.magnificationFilter = .nearest
        layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull()]
        view.layer?.addSublayer(layer)
        p.contentView = view
        panel = p
    }

    /// A new take: a new cloud, nothing shown until the first look.
    /// The bird's window is at `level` (its waveform and time share it): the shroud goes one under.
    func begin(under level: NSWindow.Level) {
        panel.level = NSWindow.Level(rawValue: level.rawValue - 1)
        token += 1
        leaving = false
        var g = SystemRandomNumberGenerator()
        cloud = Cloud(using: &g)
        drawn = nil
        line = 0
        map = nil; mapTo = nil
        layer.contents = nil
        panel.orderOut(nil)
        panel.alphaValue = 1
        stats = (0, 0, 0, 0)
    }

    /// A look at `spot`: what each part needs and the ground's colour for ink that is
    /// `white`. Nil: no look (not allowed, or it failed), so nothing is wanted.
    func look(_ patch: BirdBackdrop.Patch, at spot: Spot, white: Bool) {
        // Landed: it holds what it covers as it leaves.
        guard !cloud.landed else { return }
        var wave = BirdShroud.need(BirdBackdrop.clash(patch, in: spot.wave, white: white))
        if spot.rewind {
            // Only where words and bars sit on a backdrop that fights them.
            let m = BirdShroud.need(patch, rewind: spot, white: white)
            wave = m.v.max() ?? 0
            mapTo = m
            if map?.frame != m.frame { map = m; mapCount += 1 }
        } else {
            map = nil; mapTo = nil
        }
        let need = SIMD3(BirdShroud.need(BirdBackdrop.clash(patch, in: spot.body, white: white)),
                         wave,
                         BirdShroud.need(BirdBackdrop.clash(patch, in: spot.time, white: white)))
        let g = BirdBackdrop.ground(patch, white: white)
        cloud.look(need: need, ground: SIMD3(Float(g.x), Float(g.y), Float(g.z)))
    }

    /// The text landed: it leaves from its rim over `disappear`, as the bird holds.
    func land() { cloud.land() }

    /// No looks (the setting is off, or Screen Recording is not granted): nothing is wanted.
    /// It goes at once, and the next look grows it in again.
    func clear() {
        guard cloud.looked || panel.isVisible else { return }
        token += 1
        cloud.look(need: nil, ground: nil)
        cloud.weight = .zero
        cloud.looked = false
        cloud.reveal = 0; cloud.revealTo = 0
        map = nil; mapTo = nil
        drawn = nil
        layer.contents = nil
        panel.orderOut(nil)
    }

    /// A frame: eases, and draws if it shows and has changed. `line`: how far the time
    /// shows (0...1); `alpha`: the bird's, which it fades with.
    func step(_ dt: Double, at spot: Spot, pose: Int, line: CGFloat, alpha: CGFloat, still: Bool) {
        guard !leaving else { return }
        cloud.step(dt, pose: pose, still: still)
        // The time's lobe gathers as the time fades in, not at once.
        let want = Float(min(1, max(0, line)))
        self.line = still || abs(want - self.line) < 0.002 ? want : self.line + (want - self.line) * Float(min(1, dt / 0.3))
        let l = self.line
        guard cloud.visible(time: l) else {
            drawn = nil
            if panel.isVisible { panel.orderOut(nil); layer.contents = nil }
            return
        }
        move(spot)
        if panel.alphaValue != alpha { panel.alphaValue = alpha }
        // The rewind map eases like the lobes, and goes when the rewind closes.
        if !spot.rewind, map != nil { map = nil; mapTo = nil; mapCount += 1 }
        if let to = mapTo, var m = map, m.frame == to.frame, m.v != to.v {
            let k = still ? 1 : Float(min(1, dt / BirdShroud.gather))
            var settled = true
            for o in m.v.indices {
                let d = to.v[o] - m.v[o]
                if abs(d) < 0.004 { m.v[o] = to.v[o] } else { m.v[o] += d * k; settled = false }
                m.near[o] = max(m.near[o], to.near[o])
            }
            if settled { m.near = to.near }
            map = m; mapCount += 1
        }
        let scale = Int((panel.screen ?? NSScreen.main)?.backingScaleFactor ?? 2)
        if let d = drawn, d.0 == cloud, d.1 == spot, d.2 == l, d.3 == mapCount, d.4 == scale { return }
        guard !drawing else { stats.skipped += 1; return }
        drawing = true
        drawn = (cloud, spot, l, mapCount, scale)
        let c = cloud, s = spot, t = token, m = map
        queue.async { [weak self] in
            let start = DispatchTime.now().uptimeNanoseconds
            let field = BirdShroud.field(c, s, line: l, map: m)
            let image = BirdShroud.image(BirdShroud.pixels(field, c, size: s.frame.size, scale: scale), size: s.frame.size, scale: scale)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            DispatchQueue.main.async {
                guard let self else { return }
                self.drawing = false
                // Not for a take or leave since, nor once it went out of sight.
                guard t == self.token, !self.leaving, self.drawn != nil else { return }
                self.stats.frames += 1; self.stats.ms += ms; self.stats.worst = max(self.stats.worst, ms)
                // A new size goes in with the image drawn for it, so it is never stretched.
                if self.panel.frame.size != s.frame.size { self.panel.setFrame(s.frame, display: false) }
                self.layer.contentsScale = CGFloat(scale)
                self.layer.contents = image
                if !self.panel.isVisible { self.panel.orderFrontRegardless() }
            }
        }
    }

    /// Follows the bird at once (a drag), without waiting for a frame; a new size waits
    /// for the image drawn for it.
    func move(_ s: Spot) {
        guard panel.frame.size == s.frame.size else { return }
        if panel.frame.origin != s.frame.origin { panel.setFrameOrigin(s.frame.origin) }
    }

    /// The bird goes: fades with it over `seconds`, then out.
    func leave(_ seconds: TimeInterval) {
        guard !leaving else { return }
        leaving = true
        token += 1
        if stats.frames > 0 {
            log(String(format: "shroud: %d frames, %.2f ms avg, %.2f ms worst, %d skipped",
                       stats.frames, stats.ms / Double(stats.frames), stats.worst, stats.skipped))
        }
        guard panel.isVisible else { return }
        let t = token
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = max(0.01, seconds)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.token == t else { return }
            self.panel.orderOut(nil)
            self.layer.contents = nil
        })
    }

    static func image(_ rgba: [UInt8], size: CGSize, scale: Int = 1) -> CGImage? {
        let w = Int(size.width) * scale, h = Int(size.height) * scale
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
