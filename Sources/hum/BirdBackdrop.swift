import AppKit

/// Whether the recording bird is drawn white or black, from what it appears over.
/// Hum cannot read the pixels under it (that takes Screen Recording), so it goes
/// by what it can know: whether a window is under the bird (then the window most
/// likely follows the system's light or dark mode) and, over the bare desktop,
/// how light the wallpaper is there.
enum BirdBackdrop {
    /// White over something dark, black over something light. `windowUnder`: an
    /// app's window covers the spot. `systemDark`: dark mode is on. `wallpaper`: the
    /// wallpaper's luminance there (0...1), if known.
    static func white(windowUnder: Bool, systemDark: Bool, wallpaper: Double?) -> Bool {
        if windowUnder { return systemDark }
        return wallpaper.map { $0 < 0.5 } ?? systemDark
    }

    /// Whether another app's ordinary window covers `point` (screen points, y up).
    static func windowUnder(_ point: CGPoint) -> Bool {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let p = CGPoint(x: point.x, y: top - point.y)
        let own = Int(ProcessInfo.processInfo.processIdentifier)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int) != own,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40 else { continue }
            if r.contains(p) { return true }
        }
        return false
    }

    /// The wallpaper's luminance at `point` on `screen`, from a small copy of it
    /// filled to the screen as the Desktop does. Nil until that copy is made: the
    /// first look loads the picture off the main thread and calls `ready` when done.
    static func wallpaper(at point: CGPoint, on screen: NSScreen, ready: @escaping () -> Void) -> Double? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let size = screen.frame.size, key = "\(url.path)|\(Int(size.width))x\(Int(size.height))"
        lock.lock()
        let grid = grids[key]
        let loading = pending.contains(key)
        if grid == nil && !loading { pending.insert(key) }
        lock.unlock()
        guard let grid else {
            if !loading {
                DispatchQueue.global(qos: .utility).async {
                    let g = shrink(url, to: size)
                    lock.lock()
                    grids[key] = g ?? Grid(cols: 0, rows: 0, values: [])
                    pending.remove(key)
                    lock.unlock()
                    DispatchQueue.main.async(execute: ready)
                }
            }
            return nil
        }
        guard grid.cols > 0 else { return nil }
        let f = screen.frame
        let i = min(grid.cols - 1, max(0, Int((point.x - f.minX) / f.width * CGFloat(grid.cols))))
        let j = min(grid.rows - 1, max(0, Int((f.maxY - point.y) / f.height * CGFloat(grid.rows))))
        return grid.values[j * grid.cols + i]
    }

    private struct Grid { let cols: Int, rows: Int, values: [Double] }
    private static var grids: [String: Grid] = [:]
    private static var pending = Set<String>()
    private static let lock = NSLock()

    /// The picture filled to a screen of `size`, shrunk to a grid of luminances.
    private static func shrink(_ url: URL, to size: CGSize) -> Grid? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary) else { return nil }
        let cols = 48, rows = max(1, Int((CGFloat(cols) * size.height / size.width).rounded()))
        guard let ctx = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Aspect fill, as the Desktop shows it.
        let iw = CGFloat(image.width), ih = CGFloat(image.height), scale = max(CGFloat(cols) / iw, CGFloat(rows) / ih)
        let w = iw * scale, h = ih * scale
        ctx.draw(image, in: CGRect(x: (CGFloat(cols) - w) / 2, y: (CGFloat(rows) - h) / 2, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: cols * rows * 4)
        var values = [Double](repeating: 0, count: cols * rows)
        for row in 0..<rows {
            for col in 0..<cols {
                // The context's rows run bottom up; the grid's run top down.
                let o = ((rows - 1 - row) * cols + col) * 4
                values[row * cols + col] = (0.2126 * Double(px[o]) + 0.7152 * Double(px[o + 1]) + 0.0722 * Double(px[o + 2])) / 255
            }
        }
        return Grid(cols: cols, rows: rows, values: values)
    }
}
