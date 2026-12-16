import AppKit
import CoreAudio

/// The design's 16-unit line icons for the menu bar menu, drawn as template
/// images so they follow the menu's light, dark and highlighted text.
enum LineIcon: String, CaseIterable {
    case update, microphone, style, fillers, mute, recordings, dictionary, cheatSheet, copy, settings, shortcuts, quit
    case appearance, accessibility, welcome
    case laptop, headphones, phone, externalMic

    enum Part {
        case path(String)
        case rect(CGFloat, CGFloat, CGFloat, CGFloat, r: CGFloat)
        case circle(CGFloat, CGFloat, CGFloat, filled: Bool = false)
    }

    var parts: [Part] {
        switch self {
        case .update: [.circle(8, 8, 6), .path("M8 5v5.5M5.8 8.5L8 10.7l2.2-2.2")]
        case .microphone: [.rect(6, 2, 4, 7.5, r: 2), .path("M3.8 7.8a4.2 4.2 0 0 0 8.4 0M8 12v2")]
        case .style: [.path("M2.5 12.5L5.5 4l3 8.5M3.6 9.6h3.8"), .path("M13.5 9.2v3.3M13.5 10.8a1.9 1.9 0 1 1-3.8 0 1.9 1.9 0 0 1 3.8 0z")]
        case .fillers: [.path("M2.5 8h2M6.5 5.5v5M9 4v8M11.5 6v4"), .path("M2 13.5L14 2.5")]
        case .mute: [.path("M2.5 6h2.2L8 3.2v9.6L4.7 10H2.5z"), .path("M10.8 6.2l3 3.6M13.8 6.2l-3 3.6")]
        case .recordings: [.circle(8, 8, 6), .circle(8, 8, 2.2, filled: true)]
        case .dictionary: [.path("M3 3.2A1.2 1.2 0 0 1 4.2 2H13v10.5H4.2A1.2 1.2 0 0 0 3 13.7z"), .path("M3 13.7A1.2 1.2 0 0 0 4.2 14.9H13")]
        case .cheatSheet: [.rect(2.5, 2.5, 11, 11, r: 2), .path("M5.2 6h5.6M5.2 8.5h5.6M5.2 11h3")]
        case .copy: [.rect(5.5, 5.5, 8, 8, r: 1.5), .path("M10.5 3.5V3a1 1 0 0 0-1-1h-6a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h.5")]
        case .settings:
            [.path("M13.05 6.74L14.62 6.95L14.62 9.05L13.05 9.26L12.46 10.68L13.42 11.94L11.94 13.42L10.68 12.46L9.26 13.05L9.05 14.62L6.95 14.62L6.74 13.05L5.32 12.46L4.06 13.42L2.58 11.94L3.54 10.68L2.95 9.26L1.38 9.05L1.38 6.95L2.95 6.74L3.54 5.32L2.58 4.06L4.06 2.58L5.32 3.54L6.74 2.95L6.95 1.38L9.05 1.38L9.26 2.95L10.68 3.54L11.94 2.58L13.42 4.06L12.46 5.32Z"),
             .circle(8, 8, 2.1)]
        case .shortcuts: [.rect(1.8, 4, 12.4, 8, r: 1.5), .path("M4.3 6.6h.01M6.8 6.6h.01M9.3 6.6h.01M11.8 6.6h.01M5 9.4h6")]
        case .quit: [.path("M8 2v5.5"), .path("M4.6 4.4a5 5 0 1 0 6.8 0")]
        // A disc lit on one side: how it looks.
        case .appearance: [.circle(8, 8, 6), .path("M8 2a6 6 0 0 1 0 12z"), .path("M8 4.6h3.6M8 8h5.4M8 11.4h3.6")]
        // The figure in a circle macOS uses for Accessibility.
        case .accessibility: [.circle(8, 8, 6.2), .circle(8, 4.9, 0.9, filled: true), .path("M4.9 6.7l3.1.7 3.1-.7M8 7.4v2.4l-1.7 2.9M8 9.8l1.7 2.9")]
        // A speech bubble, its corner down at the left.
        case .welcome: [.path("M3.5 2.5h9a1.5 1.5 0 0 1 1.5 1.5v5.5a1.5 1.5 0 0 1-1.5 1.5H6.5L3 13.5V11a1.5 1.5 0 0 1-1-1.4V4a1.5 1.5 0 0 1 1.5-1.5z"), .path("M5 6.2h6M5 8.4h4")]
        case .laptop: [.rect(3, 3.5, 10, 7, r: 1), .path("M1.5 12.5h13")]
        case .headphones: [.path("M2.8 10V8a5.2 5.2 0 0 1 10.4 0v2"), .rect(2, 9.5, 2.8, 4.2, r: 1), .rect(11.2, 9.5, 2.8, 4.2, r: 1)]
        case .phone: [.rect(4.5, 1.8, 7, 12.4, r: 1.6), .path("M7 3.6h2")]
        case .externalMic: [.circle(8, 5.5, 3.5), .path("M5.5 4.5h5M5.5 6.5h5M8 9v3M5.5 14h5M8 12l-2 2M8 12l2 2")]
        }
    }

    /// The kind of input a device is, from its transport and name.
    static func forDevice(_ device: AudioInputDevice) -> LineIcon {
        if device.isBuiltIn { return .laptop }
        let name = device.name.lowercased()
        if name.contains("iphone") || device.transport == kAudioDeviceTransportTypeContinuityCaptureWired
            || device.transport == kAudioDeviceTransportTypeContinuityCaptureWireless { return .phone }
        if device.isBluetooth || ["airpods", "headphone", "headset", "beats", "buds"].contains(where: name.contains) {
            return .headphones
        }
        return .externalMic
    }

    var image: NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.setStrokeColor(NSColor.black.cgColor)
            cg.setFillColor(NSColor.black.cgColor)
            cg.setLineWidth(self == .settings ? 1.2 : 1.3)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for part in self.parts {
                switch part {
                case .path(let d):
                    cg.addPath(LineIcon.path(d))
                    cg.strokePath()
                case let .rect(x, y, w, h, r):
                    cg.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
                    cg.strokePath()
                case let .circle(x, y, r, filled):
                    cg.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                    filled ? cg.fillPath() : cg.strokePath()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The SVG path commands the icons use: M L H V A Z, absolute and relative.
    /// Arcs are circular and unrotated, as every icon here draws them.
    static func path(_ d: String) -> CGPath {
        let p = CGMutablePath()
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if ch.isLetter && ch != "e" {
                flush(); tokens.append(String(ch))
            } else if ch == " " || ch == "," {
                flush()
            } else if ch == "-" && !number.isEmpty && !number.hasSuffix("e") {
                flush(); number = "-"
            } else if ch == "." && number.contains(".") {
                flush(); number = "."
            } else {
                number.append(ch)
            }
        }
        flush()
        var i = 0
        var command: Character = "M"
        var at = CGPoint.zero
        var start = CGPoint.zero
        func next() -> CGFloat { defer { i += 1 }; return CGFloat(Double(tokens[i]) ?? 0) }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter { command = c; i += 1 }
            let relative = command.isLowercase
            let base = relative ? at : .zero
            switch command.uppercased() {
            case "M":
                at = CGPoint(x: base.x + next(), y: base.y + next())
                p.move(to: at)
                start = at
                command = relative ? "l" : "L"
            case "L":
                at = CGPoint(x: base.x + next(), y: base.y + next())
                p.addLine(to: at)
            case "H":
                at.x = (relative ? at.x : 0) + next()
                p.addLine(to: at)
            case "V":
                at.y = (relative ? at.y : 0) + next()
                p.addLine(to: at)
            case "A":
                let r = next(); _ = next(); _ = next()
                let large = next() != 0, sweep = next() != 0
                let end = CGPoint(x: base.x + next(), y: base.y + next())
                arc(p, from: at, to: end, radius: r, large: large, sweep: sweep)
                at = end
            case "Z":
                p.closeSubpath()
                at = start
            default:
                i += 1
            }
        }
        return p
    }

    /// SVG's endpoint arc as a centre, a start angle and a sweep.
    private static func arc(_ p: CGMutablePath, from a: CGPoint, to b: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let dx = b.x - a.x, dy = b.y - a.y
        let chord = hypot(dx, dy)
        guard chord > 0 else { return }
        let r = max(radius, chord / 2)
        let h = sqrt(max(0, r * r - chord * chord / 4))
        // The centre sits off the chord's midpoint, on the side the flags pick.
        let sign: CGFloat = large == sweep ? -1 : 1
        let center = CGPoint(x: mid.x + sign * h * -dy / chord, y: mid.y + sign * h * dx / chord)
        let from = atan2(a.y - center.y, a.x - center.x)
        var delta = atan2(b.y - center.y, b.x - center.x) - from
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }
        p.addRelativeArc(center: center, radius: r, startAngle: from, delta: delta)
    }
}
