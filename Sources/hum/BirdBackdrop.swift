import AppKit
import ScreenCaptureKit

/// Whether the recording bird is drawn white or black. By default it follows the
/// system: white in dark mode, black in light mode. With `birdMatchesBackground`
/// and Screen Recording allowed it looks at the small patch round it instead (one
/// still a second, about a hundred cells across, never a recording), and is white
/// over something dark and black over something light. The same look gives its
/// shroud's colour and how much each part of it needs (`BirdShroud`).
enum BirdBackdrop {
    /// White or black for a backdrop of `luminance` (0...1; nil: not looked at),
    /// `wasWhite` before. A little slack either side of the middle, so a mid-grey
    /// backdrop does not flick it back and forth.
    static func white(luminance: Double?, systemDark: Bool, wasWhite: Bool) -> Bool {
        guard let l = luminance else { return systemDark }
        if l < 0.42 { return true }
        if l > 0.58 { return false }
        return wasWhite
    }

    /// White or black for what `p` shows under `ink` (the body and waveform together)
    /// and under each of `parts` on its own. Where that holds plenty of both light and
    /// dark (a page over a black panel), each ink would need a cloud somewhere; a dark
    /// cloud reads as a shadow and a light one over black as haze, so it is white unless
    /// black needs clearly less cloud (under about half). Otherwise as `white(luminance:)`.
    static func white(_ p: Patch, ink: CGRect, parts: [CGRect], systemDark: Bool, wasWhite: Bool) -> Bool {
        var dark = 0, light = 0, n = 0
        p.forEach(in: ink) { l, _ in
            if l < 0.35 { dark += 1 } else if l > 0.65 { light += 1 }
            n += 1
        }
        guard n > 0, Double(min(dark, light)) >= 0.2 * Double(n) else {
            return white(luminance: p.luminance(in: ink), systemDark: systemDark, wasWhite: wasWhite)
        }
        // The cloud each ink needs: the most any one part clashes with it.
        let w = parts.map { clash(p, in: $0, white: true) }.max() ?? 0
        let b = parts.map { clash(p, in: $0, white: false) }.max() ?? 0
        if b < 0.45 * w { return false }
        if b > 0.55 * w { return true }
        return wasWhite
    }

    /// Whether Hum may look at the screen.
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS for Screen Recording. An app shows up in System Settings' Screen
    /// Recording list only once it really tries to capture, so this asks
    /// ScreenCaptureKit for the shareable screens: macOS adds Hum to the list and shows
    /// its prompt. If that still leaves Hum without it (the prompt was shown before
    /// and macOS stays silent now), the list opens, with Hum in it to switch on.
    static func ask() {
        guard !allowed else { return }
        Task.detached(priority: .userInitiated) {
            _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            await MainActor.run {
                guard !allowed, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Looks at what is under `rect` (screen points, y up) on `screen`, leaving out
    /// Hum's own windows, and calls `done` on main with it as a `Patch` of `width` by
    /// `height` cells (nil if it could not look). Off the main thread; cheap: one still,
    /// at most a hundred or so cells across.
    @MainActor static func sample(_ rect: CGRect, on screen: NSScreen, width: Int, height: Int,
                                  done: @escaping (Patch?) -> Void) {
        // One look at a time, and none for a while after one fails: they cannot pile up.
        guard allowed, !looking, Date() >= restUntil, width > 0, height > 0, !rect.isEmpty,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        looking = true
        let f = screen.frame
        // ScreenCaptureKit's rect is the display's, in points, from its top left.
        let source = CGRect(x: rect.minX - f.minX, y: f.maxY - rect.maxY, width: rect.width, height: rect.height)
        Task.detached(priority: .utility) {
            let value = await patch(display: id, rect: source, width: width, height: height).map {
                Patch(rect: rect, width: $0.width, height: $0.height, rgba: $0.rgba)
            }
            await MainActor.run {
                looking = false
                failures = value == nil ? failures + 1 : 0
                if value == nil { restUntil = Date().addingTimeInterval(min(30, 2 * Double(failures))) }
                done(value)
            }
        }
    }

    /// What one look saw: `rect` (screen points, y up) as `width` by `height` cells of
    /// RGBA, top row first.
    struct Patch: Sendable {
        let rect: CGRect
        let width: Int, height: Int
        let rgba: [UInt8]

        /// The cells under `r` (screen points), or nil if it covers none.
        func cells(in r: CGRect) -> (x: Range<Int>, y: Range<Int>)? {
            let c = r.intersection(rect)
            guard !c.isNull, c.width > 0, c.height > 0 else { return nil }
            let sx = Double(width) / rect.width, sy = Double(height) / rect.height
            let x0 = Int(((c.minX - rect.minX) * sx).rounded(.down)), x1 = Int(((c.maxX - rect.minX) * sx).rounded(.up))
            let y0 = Int(((rect.maxY - c.maxY) * sy).rounded(.down)), y1 = Int(((rect.maxY - c.minY) * sy).rounded(.up))
            let xs = max(0, x0)..<min(width, max(x0 + 1, x1)), ys = max(0, y0)..<min(height, max(y0 + 1, y1))
            return xs.isEmpty || ys.isEmpty ? nil : (xs, ys)
        }

        /// Each cell's luminance under `r` (all of it if nil), through `body`.
        func forEach(in r: CGRect? = nil, _ body: (_ l: Double, _ o: Int) -> Void) {
            guard let (xs, ys) = r.map({ cells(in: $0) }) ?? (0..<width, 0..<height) else { return }
            for y in ys {
                for x in xs {
                    let o = (y * width + x) * 4
                    body(BirdBackdrop.luminance(rgba[o], rgba[o + 1], rgba[o + 2]), o)
                }
            }
        }

        /// The mean luminance under `r` (all of it if nil); nil if it covers no cell.
        func luminance(in r: CGRect? = nil) -> Double? {
            var sum = 0.0, n = 0
            forEach(in: r) { l, _ in sum += l; n += 1 }
            return n > 0 ? sum / Double(n) : nil
        }
    }

    /// Luminance (0...1) of an 8-bit RGB value, as the eye weights it, without linearizing.
    static func luminance(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
        (0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)) / 255
    }

    /// How much of what is under `r` fights ink that is `white`: a cell counts from 0
    /// at luminance 0.25 to fully at 0.6 for white ink (light cells swallow white dots),
    /// mirrored for black. The mean over the cells; 0 off the patch.
    static func clash(_ p: Patch, in r: CGRect, white: Bool) -> Double {
        var sum = 0.0, n = 0
        p.forEach(in: r) { l, _ in
            sum += min(1, max(0, white ? (l - 0.25) / 0.35 : (0.75 - l) / 0.35))
            n += 1
        }
        return n > 0 ? sum / Double(n) : 0
    }

    /// The ground under ink that is `white`: the darkest 40% of the patch for white ink,
    /// the lightest 40% for black, averaged in RGB (0...1), then pushed toward black
    /// (luminance at most 0.12) or white (at least 0.88) only as far as the ink needs.
    static func ground(_ p: Patch, white: Bool) -> SIMD3<Double> {
        // A histogram by luminance with each bin's RGB summed: no sort.
        var count = [Int](repeating: 0, count: 256), rgb = [SIMD3<Double>](repeating: .zero, count: 256)
        var n = 0
        p.forEach { l, o in
            let bin = min(255, Int(l * 255))
            count[bin] += 1
            rgb[bin] += SIMD3(Double(p.rgba[o]), Double(p.rgba[o + 1]), Double(p.rgba[o + 2]))
            n += 1
        }
        guard n > 0 else { return white ? SIMD3(0.05, 0.05, 0.05) : SIMD3(0.95, 0.95, 0.95) }
        let want = Int((Double(n) * 0.4).rounded(.up))
        var got = 0, sum = SIMD3<Double>.zero
        for i in 0..<256 {
            let bin = white ? i : 255 - i
            guard count[bin] > 0 else { continue }
            let take = min(count[bin], want - got)
            sum += rgb[bin] * (Double(take) / Double(count[bin]))
            got += take
            if got >= want { break }
        }
        var c = sum / Double(max(1, got)) / 255
        let l = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
        if white, l > 0.12 { c *= 0.12 / l }
        if !white, l < 0.88 { let m = (0.88 - l) / (1 - l); c += (SIMD3(1, 1, 1) - c) * m }
        return c
    }

    /// Main-thread state: a look under way, failures in a row, no looks before `restUntil`.
    @MainActor private static var looking = false
    @MainActor private static var failures = 0
    @MainActor private static var restUntil = Date.distantPast

    /// The display and the windows to leave out, kept for a while: fetching them is
    /// the costly part, and Hum's own windows do not change.
    private static let cache = FilterCache()

    private static func patch(display id: CGDirectDisplayID, rect: CGRect, width: Int, height: Int) async -> (width: Int, height: Int, rgba: [UInt8])? {
        guard let filter = await cache.filter(for: id) else { return nil }
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = width
        config.height = height
        config.showsCursor = false
        config.capturesAudio = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            await cache.forget(id)
            return nil
        }
        return pixels(image, width: width, height: height)
    }

    /// `image` drawn into `width` by `height` cells of RGBA, top row first.
    static func pixels(_ image: CGImage, width w: Int, height h: Int) -> (width: Int, height: Int, rgba: [UInt8])? {
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (w, h, rgba) : nil
    }

    /// The mean luminance of `image`.
    static func mean(_ image: CGImage) -> Double? {
        guard let p = pixels(image, width: 16, height: 16) else { return nil }
        return Patch(rect: CGRect(x: 0, y: 0, width: 16, height: 16), width: p.width, height: p.height, rgba: p.rgba).luminance()
    }

    private actor FilterCache {
        private var filters: [CGDirectDisplayID: (SCContentFilter, Date)] = [:]

        func filter(for id: CGDirectDisplayID) async -> SCContentFilter? {
            if let (f, at) = filters[id], Date().timeIntervalSince(at) < 60 { return f }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
            // Hum's own windows left out; if it cannot find itself, it does not look at all.
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            guard !own.isEmpty else { return nil }
            let f = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            filters[id] = (f, Date())
            return f
        }

        func forget(_ id: CGDirectDisplayID) { filters[id] = nil }
    }
}
