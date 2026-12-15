import AppKit

/// What the pill looks like, from Settings › Appearance: the waveform's
/// style, the corners, how much of the desktop shows through and the
/// colours. The defaults are the pill as it always was.
struct PillLook: Equatable {
    enum Wave: String, Codable, CaseIterable {
        case bars, halftone, silk, weave, steps, waterfall, mosaic
        var title: String { rawValue.capitalized }
    }

    enum Corners: String, Codable, CaseIterable {
        case capsule, rounded, square
        var title: String { rawValue.capitalized }
        /// The radius for a pill `height` tall (a rewind makes it taller).
        func radius(_ height: CGFloat) -> CGFloat {
            switch self {
            case .capsule: return min(height / 2, PillStyle.size.height / 2)
            case .rounded: return 9
            case .square: return 3
            }
        }
    }

    /// The colours the pill uses: the glass, the waveform and the lights.
    /// Each is an sRGB hex such as "#FF5A4E" in the config file.
    struct Colors: Codable, Equatable {
        var background: String?
        var waveform: String?
        var recording: String?
        var transcribing: String?
        var copied: String?
        var cancelArmed: String?
        var sendArmed: String?

        static let defaults: [WritableKeyPath<Colors, String?>: NSColor] = [
            \.background: PillStyle.srgb(0x1A1A1E), \.waveform: PillStyle.bar, \.recording: PillStyle.coral,
            \.transcribing: PillStyle.ice, \.copied: PillStyle.sky, \.cancelArmed: PillStyle.amber, \.sendArmed: PillStyle.mint,
        ]

        /// The colour at `key`, or its default when unset or not a colour.
        func color(_ key: WritableKeyPath<Colors, String?>) -> NSColor {
            self[keyPath: key].flatMap(PillLook.color(hex:)) ?? Colors.defaults[key]!
        }
    }

    var wave: Wave = .halftone
    var corners: Corners = .capsule
    /// Whether the desktop shows through, blurred.
    var transparent = true
    /// How much shows through, 5...80 percent. 24 is the pill's long-standing glass.
    var transparency: Double = 24
    var colors = Colors()

    static let transparencyRange: ClosedRange<Double> = 5...80

    init() {}

    init(_ config: Config) {
        wave = config.pillWave
        corners = config.pillCorners
        transparent = config.pillTransparent
        transparency = min(PillLook.transparencyRange.upperBound, max(PillLook.transparencyRange.lowerBound, config.pillTransparency))
        colors = config.pillColors
    }

    /// The glass tint: the background colour, as opaque as the transparency leaves it.
    var tint: NSColor {
        colors.color(\.background).withAlphaComponent(transparent ? CGFloat(1 - transparency / 100) : 1)
    }

    static func color(hex: String) -> NSColor? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return PillStyle.srgb(v)
    }

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func b(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
    }
}
