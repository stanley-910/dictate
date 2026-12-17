import AppKit

/// How the pill looks: its size, palette and the small bits of math behind the
/// waveform's shape and the recording light. Fixed sRGB colours, because the
/// pill is always dark graphite glass whatever the system appearance, so the
/// same values hold on a light desktop and in offscreen samples.
enum PillStyle {
    /// The resting pill. It widens only for a label that would not fit.
    static let size = NSSize(width: 192, height: 36)
    /// The widest a label may make it; beyond this a label is truncated.
    static let maxWidth: CGFloat = 340

    // MARK: Layout

    /// The recording light's centre from the left edge, and its radius.
    static let lightX: CGFloat = 17, lightRadius: CGFloat = 3.5
    /// Where a label starts, and its gap before the bars.
    static let labelX: CGFloat = 29, labelGap: CGFloat = 9
    /// The bars' right inset, and the least run of bars a label leaves.
    static let rightInset: CGFloat = 15, minWave: CGFloat = 44
    /// The tallest bar leaves this much glass above and below it.
    static let barPad: CGFloat = 7
    static let barWidth: CGFloat = 2.4, barGap: CGFloat = 2
    /// Silk's lift on its envelope: flat, so quiet stays quiet and speech fills more.
    static let silkGain: CGFloat = 1.35
    /// The flat ⎋ badge shown after a first Escape.
    static let keycap = NSSize(width: 24, height: 18)

    /// The pill's typeface, from Settings › Appearance: a family (nil: the
    /// system's) and the label's size. Set from the config, on main.
    struct Typeface: Equatable {
        var family: String?
        var size: CGFloat = 11.5
        init(family: String? = nil, size: CGFloat = 11.5) { self.family = family; self.size = size }
        init(_ config: Config) { self.init(family: config.pillFont, size: CGFloat(config.pillFontSize)) }
    }
    static var typeface = Typeface() {
        didSet { if typeface != oldValue { fonts = [:] } }
    }
    private static var fonts: [String: NSFont] = [:]

    static var labelFont: NSFont { font(size: typeface.size, weight: .medium) }

    /// The typeface at `size` and `weight`, with digits all one width where the
    /// font has them, so a running clock does not jiggle. A family that is not
    /// installed, or not found, falls back to the system font.
    static func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let key = "\(size) \(weight.rawValue)"
        if let f = fonts[key] { return f }
        var f = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        if let family = typeface.family.flatMap(PillStyle.family),
           let named = NSFontManager.shared.font(withFamily: family, traits: [], weight: PillStyle.managerWeight(weight), size: size)
                ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            let even: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
            f = NSFont(descriptor: named.fontDescriptor.addingAttributes([.featureSettings: [even]]), size: size) ?? named
        }
        fonts[key] = f
        return f
    }

    /// `weight` on NSFontManager's 0-15 scale (5 regular, 9 bold).
    static func managerWeight(_ weight: NSFont.Weight) -> Int {
        switch weight {
        case .regular: 5
        case .medium: 6
        case .semibold: 8
        default: weight.rawValue > NSFont.Weight.semibold.rawValue ? 9 : 5
        }
    }

    /// The family to draw with for `pillFont`: a family name as it is, or a font
    /// file's path (`/…` or `~/…`), loaded for Hum alone, as the family it holds.
    /// nil: a file that is not there or holds no font.
    static func family(_ setting: String) -> String? {
        guard isFontFile(setting) else { return setting }
        let path = (setting as NSString).expandingTildeInPath
        if let known = loaded[path] { return known }
        let url = URL(fileURLWithPath: path)
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let name = descriptors.lazy.compactMap({ CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }).first
        else { return nil }
        // Loaded for this process only: nothing is installed in Font Book. One already
        // loaded (or installed) is fine as it is.
        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0
            guard code == CTFontManagerError.alreadyRegistered.rawValue else { return nil }
        }
        // Only a family that now draws: else the system font, as for a family not installed.
        guard NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: 12) != nil else { return nil }
        loaded[path] = name
        return name
    }
    private static var loaded: [String: String] = [:]

    /// A `pillFont` that names a font file rather than a family.
    static func isFontFile(_ setting: String) -> Bool { setting.hasPrefix("/") || setting.hasPrefix("~/") }

    /// The pill's width for a label `label` points wide (0: none): the resting
    /// width unless the label and a short run of bars need more, capped at `maxWidth`.
    static func width(label: CGFloat, resting: CGFloat = size.width) -> CGFloat {
        guard label > 0 else { return resting }
        let need = labelX + label + labelGap + minWave + rightInset
        return min(max(maxWidth, resting), max(resting, ceil(need)))
    }

    /// How many bars fill the resting pill's track.
    static var bars: Int {
        let track = size.width - labelX - rightInset
        return Int((track + barGap) / (barWidth + barGap))
    }

    /// How many bars fill the widest pill's track.
    static var maxBars: Int {
        let track = PillWidth.range.upperBound - labelX - rightInset
        return Int((track + barGap) / (barWidth + barGap))
    }

    // MARK: Waveform

    /// Height and brightness envelope for bar `i` of `n` visible ones: 1 across
    /// the middle, easing down toward both ends so the wave fades in rather
    /// than stopping at a hard edge. Never below `taperFloor`.
    static func taper(_ i: Int, of n: Int) -> CGFloat {
        guard n > 1 else { return 1 }
        let edge = max(1, CGFloat(n) * taperShare)
        let d = CGFloat(min(i, n - 1 - i))
        guard d < edge else { return 1 }
        let t = (d + 0.5) / edge
        let s = t * t * (3 - 2 * t)
        return taperFloor + (1 - taperFloor) * s
    }
    static let taperShare: CGFloat = 0.22, taperFloor: CGFloat = 0.3

    /// `taper` along a continuous run `count` bars long, at `u` (0...1) of the way across.
    static func taper(at u: CGFloat, count: CGFloat) -> CGFloat {
        guard count > 1 else { return 1 }
        let edge = max(1, count * taperShare)
        let d = min(u, 1 - u) * (count - 1)
        guard d < edge else { return 1 }
        let t = (max(0, d) + 0.5) / edge
        return taperFloor + (1 - taperFloor) * t * t * (3 - 2 * t)
    }

    /// One frame of the level the bars follow: a quick but eased attack, a
    /// slower release, landing exactly on silence.
    static func follow(_ current: Float, toward target: Float) -> Float {
        let next = target > current ? current + (target - current) * 0.6 : max(target, current * 0.84)
        return next < 0.01 ? target : next
    }

    // MARK: Send

    /// While a Return waits, a band of mint crosses the bars. For a bar
    /// `distance` from the band's centre (in pill-track widths): how far
    /// toward mint it is tinted and how bright it is drawn. Bars away from
    /// the band stay dim and faintly green, so the pill never looks idle.
    static func sendWash(_ distance: CGFloat) -> (mint: CGFloat, alpha: CGFloat) {
        let t = max(0, 1 - abs(distance) / sendBand)
        let s = t * t * (3 - 2 * t)
        return (sendRest.mint + (1 - sendRest.mint) * s, sendRest.alpha + (1 - sendRest.alpha) * s)
    }
    /// Half the band's width, and a bar's tint and brightness outside it.
    static let sendBand: CGFloat = 0.3
    static let sendRest: (mint: CGFloat, alpha: CGFloat) = (0.35, 0.4)
    /// With Reduce Motion the bars hold one even mint instead.
    static let sendStill: (mint: CGFloat, alpha: CGFloat) = (0.8, 0.8)

    // MARK: Palette

    static func srgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    static let coral = srgb(0xFF5A4E)
    static let amber = srgb(0xFFC45C)
    static let violet = srgb(0xC3A6FF)
    /// Violet light enough to read as text on the glass.
    static let lilac = srgb(0xD7C4FF)
    static let tangerine = srgb(0xFFA24C)
    static let ice = srgb(0x8CC8FF)
    static let slate = srgb(0x9A9AA2)
    static let mint = srgb(0x5EDC8A)
    /// Mint for text in a window: the pill's own on dark, deep enough to
    /// read on light.
    static let mintText = NSColor(name: "humMintText") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? srgb(0x5EDC8A) : srgb(0x1B8A4A)
    }
    static let sky = srgb(0x6FB2FF)

    /// Labels: primary for what to act on, secondary for what is only news.
    static let primaryText = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92)
    static let secondaryText = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.72)
    static let bar = srgb(0xF6F6F8)

    /// The glass: a graphite tint over the HUD material, dense enough that a
    /// white desktop behind it still leaves the labels readable.
    static let tint = srgb(0x1A1A1E, 0.76)
    static let tintHighContrast = srgb(0x121214, 0.94)

    /// The recording bird's state colours, over whatever is under it: the pill's own
    /// over a dark backdrop (a white bird), deeper ones over a light one (a black bird),
    /// so they read on both.
    enum BirdTint {
        case amber, violet, mint, grey
        func color(white: Bool) -> NSColor {
            switch self {
            case .amber: white ? PillStyle.amber : srgb(0xD98A0B)
            case .violet: white ? PillStyle.violet : srgb(0x7B55E0)
            case .mint: white ? PillStyle.mint : srgb(0x1FA055)
            case .grey: white ? srgb(0x98989D) : srgb(0x8E8E93)
            }
        }
    }

    /// A mode's light, bar and label colours.
    struct Tone {
        let light: NSColor
        let bars: NSColor
        let text: NSColor
    }

    static func tone(_ mode: Indicator.Mode, _ look: PillLook = PillLook()) -> Tone {
        let c = look.colors, bar = c.color(\.waveform)
        switch mode {
        case .recording: return Tone(light: c.color(\.recording), bars: bar, text: primaryText)
        // Muted: the red light and the bars go grey; the clock runs on.
        case .muted: return Tone(light: slate, bars: slate, text: secondaryText)
        case .armed:
            let amber = c.color(\.cancelArmed)
            return Tone(light: amber, bars: mix(bar, amber, 0.55), text: amber)
        case .ending: return Tone(light: violet, bars: mix(bar, violet, 0.45), text: lilac)
        case .micIssue: return Tone(light: tangerine, bars: bar.withAlphaComponent(0.5), text: primaryText)
        case .noMic: return Tone(light: tangerine, bars: slate, text: primaryText)
        case .transcribing: return Tone(light: c.color(\.transcribing), bars: bar, text: secondaryText)
        // Tangerine as for No input: the fix is the same, check the microphone.
        case .nothing: return Tone(light: tangerine, bars: slate, text: primaryText)
        // Nothing said: no fault to fix, so the quiet grey of old.
        case .silent: return Tone(light: slate, bars: slate, text: secondaryText)
        case .sendArmed: return Tone(light: c.color(\.sendArmed), bars: bar, text: primaryText)
        case .copied: return Tone(light: c.color(\.copied), bars: bar, text: primaryText)
        // Landed: the send's green, as a Return going out is the same success.
        case .pasted, .sent:
            let green = c.color(\.sendArmed)
            return Tone(light: green, bars: mix(bar, green, PillClock.pastedTint), text: primaryText)
        }
    }

    /// `a` moved `t` of the way to `b`, alpha kept from `a`.
    static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let a = a.usingColorSpace(.sRGB) ?? a, b = b.usingColorSpace(.sRGB) ?? b
        return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                       green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                       blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t,
                       alpha: a.alphaComponent)
    }

    // MARK: Contrast

    /// `top` composited over `bottom` (opaque), in sRGB.
    static func over(_ top: NSColor, _ bottom: NSColor) -> NSColor {
        let t = top.usingColorSpace(.sRGB) ?? top, b = bottom.usingColorSpace(.sRGB) ?? bottom
        let a = t.alphaComponent
        return NSColor(srgbRed: t.redComponent * a + b.redComponent * (1 - a),
                       green: t.greenComponent * a + b.greenComponent * (1 - a),
                       blue: t.blueComponent * a + b.blueComponent * (1 - a), alpha: 1)
    }

    /// WCAG relative luminance of an opaque sRGB colour.
    static func luminance(_ c: NSColor) -> CGFloat {
        let c = c.usingColorSpace(.sRGB) ?? c
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }

    /// WCAG contrast of `text` on the glass `tint` over a `backdrop`, with no
    /// help from the blur: the worst case the material can only improve.
    static func contrast(_ text: NSColor, tint: NSColor = PillStyle.tint, backdrop: NSColor) -> CGFloat {
        let glass = over(tint, backdrop)
        let a = luminance(over(text, glass)), b = luminance(glass)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
