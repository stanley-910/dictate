import AppKit
import ScreenCaptureKit

/// Whether the recording bird is drawn white or black. By default it follows the
/// system: white in dark mode, black in light mode. With `birdMatchesBackground`
/// and Screen Recording allowed it looks at the patch under it instead (a still of
/// a few pixels, never a recording), about once a second, and is white over
/// something dark and black over something light.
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
    /// Hum's own windows, and calls `done` on main with its mean luminance (nil if
    /// it could not look). Off the main thread; cheap: a still a few pixels across.
    @MainActor static func sample(_ rect: CGRect, on screen: NSScreen, done: @escaping (Double?) -> Void) {
        // One look at a time, and none for a while after one fails: they cannot pile up.
        guard allowed, !looking, Date() >= restUntil,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        looking = true
        let f = screen.frame
        // ScreenCaptureKit's rect is the display's, in points, from its top left.
        let source = CGRect(x: rect.minX - f.minX, y: f.maxY - rect.maxY, width: rect.width, height: rect.height)
        Task.detached(priority: .utility) {
            let value = await luminance(display: id, rect: source)
            await MainActor.run {
                looking = false
                failures = value == nil ? failures + 1 : 0
                if value == nil { restUntil = Date().addingTimeInterval(min(30, 2 * Double(failures))) }
                done(value)
            }
        }
    }

    /// Main-thread state: a look under way, failures in a row, no looks before `restUntil`.
    @MainActor private static var looking = false
    @MainActor private static var failures = 0
    @MainActor private static var restUntil = Date.distantPast

    /// The display and the windows to leave out, kept for a while: fetching them is
    /// the costly part, and Hum's own windows do not change.
    private static let cache = FilterCache()

    private static func luminance(display id: CGDirectDisplayID, rect: CGRect) async -> Double? {
        guard let filter = await cache.filter(for: id) else { return nil }
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = 16
        config.height = 16
        config.showsCursor = false
        config.capturesAudio = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            await cache.forget(id)
            return nil
        }
        return mean(image)
    }

    /// The mean luminance of `image`.
    static func mean(_ image: CGImage) -> Double? {
        let w = 16, h = 16
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var sum = 0.0
        for i in 0..<(w * h) {
            let o = i * 4
            sum += 0.2126 * Double(px[o]) + 0.7152 * Double(px[o + 1]) + 0.0722 * Double(px[o + 2])
        }
        return sum / Double(w * h) / 255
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
