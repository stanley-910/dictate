import AppKit
// render.swift icon.json outdir : writes AppIcon.iconset and AppIconNight.iconset
let args = CommandLine.arguments
let data = try! Data(contentsOf: URL(fileURLWithPath: args[1]))
let json = try! JSONSerialization.jsonObject(with: data) as! [String: [String: Any]]
func color(_ s: String) -> NSColor {
    if s.hasPrefix("#") {
        let v = UInt32(s.dropFirst(), radix: 16)!
        return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    let n = s.dropFirst(5).dropLast().split(separator: ",").map { CGFloat(Double($0.trimmingCharacters(in: .whitespaces))!) }
    return NSColor(srgbRed: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: n[3])
}
func png(_ key: String, px: Int) -> Data {
    let d = json[key]!
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let s = CGFloat(px) / 1024
    // SVG space (y down) to the bitmap (y up).
    cg.translateBy(x: 0, y: CGFloat(px)); cg.scaleBy(x: s, y: -s)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -12 / s * s), blur: 28, color: NSColor(white: 0, alpha: 0.28).cgColor)
    cg.setFillColor(color(d["bg"] as! String).cgColor)
    cg.addPath(shape); cg.fillPath()
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(shape); cg.clip()
    for c in d["circles"] as! [[Any]] {
        let x = c[0] as! Double, y = c[1] as! Double, r = c[2] as! Double
        cg.setFillColor(color(c[3] as! String).cgColor)
        cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    cg.restoreGState()
    cg.setStrokeColor(color(d["rim"] as! String).cgColor)
    cg.setLineWidth(2)
    cg.addPath(CGPath(roundedRect: body.insetBy(dx: 1, dy: 1), cornerWidth: 184, cornerHeight: 184, transform: nil)); cg.strokePath()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
let out = URL(fileURLWithPath: args[2])
for (kind, name) in [("paper", "AppIcon"), ("night", "AppIconNight")] {
    let dir = out.appendingPathComponent("\(name).iconset")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for pt in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let key = kind + (pt >= 64 ? "19" : "22")
            let file = scale == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
            try! png(key, px: pt * scale).write(to: dir.appendingPathComponent(file))
        }
    }
    try! png(kind + "19", px: 1024).write(to: out.appendingPathComponent("\(name)-1024.png"))
}
