import AppKit
import Testing
@testable import hum

/// Gaz's tour: the steps it walks and what he says.
struct WelcomeTourTests {
    typealias T = WelcomeTour
    static let key = "control+space"

    /// Walking the happy path: hello, a dictation, a rewind, the look, goodbye.
    @Test func happyPath() {
        var step = T.Step.hello
        var said: [String] = []
        for e in [T.Event.helloSaid, .started, .delivered, .next, .started, .rewound, .rewound, .delivered, .next, .started, .delivered, .next] {
            let (s, line) = T.after(step, e, key: Self.key)
            step = s
            if let line { said.append(line) }
        }
        #expect(step == .goodbye)
        #expect(said == [T.Line.yourTurn(Self.key), T.Line.listening(Self.key), T.Line.landed, T.Line.rewindLesson,
                         T.Line.rewound(Self.key), T.Line.rewindDone, T.Line.look, T.Line.goodbye])
    }

    @Test func offThePath() {
        // Nothing heard goes back to trying, and says so.
        #expect(T.after(.listening, .nothingHeard, key: Self.key) == (.yourTurn, T.Line.nothingHeard))
        // A take in the rewind lesson that never rewound asks again; so does a cancel.
        #expect(T.after(.rewindLesson, .delivered, key: Self.key) == (.rewindLesson, T.Line.noRewind))
        #expect(T.after(.rewound, .cancelled, key: Self.key) == (.rewindLesson, T.Line.rewindAgain))
        // The lesson can be passed over.
        #expect(T.after(.rewindLesson, .next, key: Self.key) == (.look, T.Line.look))
        // Skip from anywhere ends it; nothing after goodbye.
        for s in [T.Step.hello, .yourTurn, .listening, .landed, .rewindLesson, .rewound, .rewindLanded, .look] {
            #expect(T.after(s, .skip, key: Self.key) == (.goodbye, T.Line.goodbye))
        }
        #expect(T.after(.goodbye, .started, key: Self.key) == (.goodbye, nil))
        // A nudge when nothing happens.
        #expect(T.after(.yourTurn, .idle, key: Self.key) == (.yourTurn, T.Line.whenReady))
        // The real key is named.
        #expect(T.Line.yourTurn("⌥ Space").contains("⌥ Space"))
    }

    /// The bubble never resizes as words appear, and wraps long lines.
    @MainActor @Test func bubbleSizes() {
        let short = SpeechBubble.size(for: T.Line.hello), long = SpeechBubble.size(for: T.Line.rewindLesson)
        #expect(short.width <= SpeechBubble.maxTextWidth + 2 * SpeechBubble.padding.width + SpeechBubble.tail + 2 * BubbleView.margin)
        #expect(long.height > short.height)
        // On the beak's side either way.
        let bird = NSRect(x: 500, y: 300, width: 120, height: 100)
        #expect(SpeechBubble.origin(bird: bird, size: short, facing: 1).x > bird.midX)
        #expect(SpeechBubble.origin(bird: bird, size: short, facing: -1).x + short.width < bird.midX)
    }

    /// Gaz and his bubble over the practice window, to look at:
    /// The take's bird starts where Gaz stands, and Gaz comes back where it
    /// stood: a window origin and a body position map back and forth.
    @Test @MainActor func birdsHandOverInPlace() {
        for p in [CGPoint(x: 812, y: 455), CGPoint(x: 40.5, y: 1000.25)] {
            let back = RecordingBird.position(ofWindowAt: RecordingBird.windowOrigin(for: p))
            #expect(abs(back.x - p.x) <= 0.5 && abs(back.y - p.y) <= 0.5)
        }
    }

    /// Gaz stands far enough off the window that the waveform under him stays off it,
    /// leaning his most toward it.
    @Test func gazStandsClearOfTheWindow() {
        let edge = T.besideWindow - Indicator.bareWidth / 2 - abs(RecordingBird.spanOffset(face: -1)) - BirdMotion.Hover.most
        #expect(edge > 0)
    }

    /// The practice window's lesson strip follows the steps.
    @Test func lessonStrip() {
        #expect(T.progress(.yourTurn) == .init(current: 0, done: 0))
        #expect(T.progress(.listening) == .init(current: 0, done: 0))
        #expect(T.progress(.landed) == .init(current: 1, done: 1))
        #expect(T.progress(.rewindLesson) == .init(current: 1, done: 1))
        #expect(T.progress(.rewindLanded) == .init(current: 2, done: 2))
        #expect(T.progress(.look) == .init(current: 2, done: 2))
        #expect(T.progress(.goodbye) == .init(current: 3, done: 3))
    }

    /// The tail tip hangs `gap` above the top of his head, on whichever side he
    /// faces, with the bubble out on that side.
    @Test @MainActor func bubbleSitsAboveHisHead() {
        let bird = NSRect(x: 500, y: 300, width: BirdView.size.width, height: BirdView.size.height)
        let size = SpeechBubble.size(for: T.Line.hello), m = BubbleView.margin
        let headTop = bird.minY + bird.height * SpeechBubble.head.y
        for facing in [CGFloat(1), -1] {
            let o = SpeechBubble.origin(bird: bird, size: size, facing: facing)
            let tip = NSPoint(x: facing > 0 ? o.x + m : o.x + size.width - m, y: o.y + m)
            let headX = facing > 0 ? bird.minX + bird.width * SpeechBubble.head.x : bird.maxX - bird.width * SpeechBubble.head.x
            #expect(abs(tip.y - (headTop + SpeechBubble.gap)) <= 0.5)
            #expect(abs(tip.x - headX) <= 0.5)
            #expect(facing > 0 ? o.x + size.width > bird.maxX : o.x < bird.minX)
        }
    }

    /// A line that wraps is narrowed to even lines without gaining one.
    @Test @MainActor func bubbleLinesComeOutEven() {
        let text = T.Line.noRewind
        let s = BubbleView.attributed(text, shown: text.count)
        let full = s.boundingRect(with: NSSize(width: SpeechBubble.maxTextWidth, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let even = SpeechBubble.textSize(for: text)
        #expect(even.width < ceil(full.width) - 10)
        #expect(even.height == ceil(full.height))
    }

    /// One scene: Gaz at rest on a light or dark backdrop, his bubble saying
    /// `text` with `shown` characters out, grown out to `screen`, drawn
    /// into the current context at `origin` (points, y up).
    @MainActor static func drawScene(at origin: NSPoint, size: NSSize, dark: Bool, facing: CGFloat,
                                     text: String, shown: Int, screen: CGFloat?, notes: BubbleView.Notes = .init()) {
        (dark ? PillStyle.srgb(0x2A2A2F) : PillStyle.srgb(0xEDEBE6)).setFill()
        NSRect(origin: origin, size: size).fill()
        let birdFrame = NSRect(origin: NSPoint(x: origin.x + (facing > 0 ? 24 : size.width - 24 - BirdView.size.width), y: origin.y + 18),
                               size: BirdView.size)
        let b = BirdView(frame: NSRect(origin: .zero, size: BirdView.size))
        b.white = dark
        for _ in 0..<10 { b.show(phi: 0, amp: 0, face: facing, heart: 1.1, waves: [], clock: "") }
        NSImage(size: BirdView.size, flipped: true) { r in b.draw(r); return true }.draw(in: birdFrame)
        guard let screen else { return }
        let bs = SpeechBubble.size(for: text)
        let bo = SpeechBubble.origin(bird: birdFrame, size: bs, facing: facing)
        let v = BubbleView(frame: NSRect(origin: .zero, size: bs))
        v.text = text; v.shown = shown; v.tailLeft = facing > 0; v.screen = screen; v.white = dark; v.notes = notes
        NSImage(size: bs, flipped: false) { r in v.draw(r); return true }.draw(in: NSRect(origin: bo, size: bs))
    }

    @MainActor static func bitmap(_ size: NSSize, scale: CGFloat, _ draw: () -> Void) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// HUM_KEYS=/tmp/keys swift test --filter keycapRender
    /// The keycaps at 2x, each as shown and with its keys held: Gaz's line over a
    /// light and a dark backdrop, Next in the practice window, and the hints capsule.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_KEYS"] != nil))
    @MainActor func keycapRender() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_KEYS"]!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        PillStyle.typeface = .init(family: "Charter")
        defer { Keycap.pretendHeld = nil }
        let cell = NSSize(width: 420, height: 150), ps = PracticeView.size
        let line = T.Line.yourTurn(Self.key), held: [Set<CGKeyCode>] = [[], [59, 49]]
        let size = NSSize(width: cell.width * 2, height: cell.height * 2 + ps.height + 40 + 60)
        let sheet = Self.bitmap(size, scale: 2) {
            for (col, keys) in held.enumerated() {
                Keycap.pretendHeld = keys.isEmpty ? [] : keys.union([36, 53])
                let x = CGFloat(col) * cell.width
                for (row, dark) in [false, true].enumerated() {
                    let y = size.height - CGFloat(row + 1) * cell.height
                    NSGraphicsContext.saveGraphicsState()
                    NSAffineTransform(transform: { let t = AffineTransform(translationByX: x, byY: y); return t }()).concat()
                    Self.drawScene(at: .zero, size: cell, dark: dark, facing: 1, text: line, shown: line.count, screen: 1)
                    NSGraphicsContext.restoreGraphicsState()
                }
                let py = size.height - 2 * cell.height - ps.height - 40
                PillStyle.srgb(0xD9D6CF).setFill()
                NSRect(x: x, y: py, width: cell.width, height: ps.height + 40).fill()
                let v = PracticeView(frame: NSRect(origin: .zero, size: ps))
                v.text.string = "Testing one two, this is my first dictation."
                v.next.isHidden = false
                v.progress = T.progress(.landed)
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                let img = NSImage(size: ps); img.addRepresentation(rep)
                let w = cell.width - 20
                img.draw(in: NSRect(x: x + 10, y: py + 20, width: w, height: ps.height * w / ps.width))
                PillStyle.srgb(0x2A2A2F).setFill()
                NSRect(x: x, y: 0, width: cell.width, height: 60).fill()
                let h = KeyHints.HintsView()
                h.hints = KeyHints.hints(Config())
                h.frame = NSRect(x: 0, y: 0, width: ceil(h.width), height: KeyHints.height)
                let hr = h.bitmapImageRepForCachingDisplay(in: h.bounds)!
                h.cacheDisplay(in: h.bounds, to: hr)
                let himg = NSImage(size: h.frame.size); himg.addRepresentation(hr)
                himg.draw(in: NSRect(x: x + (cell.width - h.frame.width) / 2, y: 18, width: h.frame.width, height: h.frame.height))
            }
        }
        try sheet.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("keycaps.png"))
    }

    /// HUM_TOUR=/tmp/tour.png swift test --filter tourRender
    /// Gaz and his bubble at 2x, beside the path given: `tour-sheet.png`, both
    /// facings over a light and a dark backdrop with a short line and the
    /// longest, then the screening-in frames; and `tour-light.png` and
    /// `tour-dark.png`, the bubble coming and going as an animated PNG on the
    /// real frame times (the bird's 12 a second, then a word every 0.11 s).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_TOUR"] != nil))
    @MainActor func tourRender() throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_TOUR"]!)
        let dir = out.deletingLastPathComponent(), stem = out.deletingPathExtension().lastPathComponent
        PillStyle.typeface = .init(family: "Charter")
        let cell = NSSize(width: 420, height: 190), scale: CGFloat = 2
        let cases: [(dark: Bool, facing: CGFloat, text: String, screen: CGFloat)] = [
            (false, 1, T.Line.hello, 1), (false, -1, T.Line.rewindLesson, 1),
            (true, 1, T.Line.rewindLesson, 1), (true, -1, T.Line.yourTurn(Self.key), 1),
        ] + SpeechBubble.screenIn.dropLast().map { (false, 1, T.Line.hello, $0) }
          + SpeechBubble.screenIn.dropLast().map { (true, 1, T.Line.hello, $0) }
        let sheet = Self.bitmap(NSSize(width: cell.width, height: cell.height * CGFloat(cases.count)), scale: scale) {
            for (row, c) in cases.enumerated() {
                Self.drawScene(at: NSPoint(x: 0, y: CGFloat(cases.count - 1 - row) * cell.height), size: cell, dark: c.dark,
                               facing: c.facing, text: c.text, shown: c.text.count, screen: c.screen)
            }
        }
        try sheet.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(stem)-sheet.png"))

        for (dark, facing, text) in [(false, CGFloat(1), T.Line.hello), (true, -1, T.Line.rewindLesson)] {
            // (screen, shown, seconds held)
            let tick = 1 / BirdFlight.fps
            var frames: [(CGFloat?, Int, Double)] = [(nil, 0, 0.6)]
            frames += SpeechBubble.screenIn.dropLast().map { ($0, 0, tick) }
            frames.append((1, 0, 0.11))
            var at = 0
            for w in text.split(separator: " ") { at += w.count; frames.append((1, min(at, text.count), 0.11)); at += 1 }
            frames[frames.count - 1].2 = 1.8
            frames += SpeechBubble.screenIn.dropLast().reversed().map { ($0, text.count, tick) }
            frames.append((nil, 0, 0.4))
            let url = dir.appendingPathComponent("\(stem)-\(dark ? "dark" : "light").png")
            let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, frames.count, nil)!
            CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
            for (screen, shown, hold) in frames {
                let rep = Self.bitmap(cell, scale: scale) {
                    Self.drawScene(at: .zero, size: cell, dark: dark, facing: facing, text: text, shown: shown, screen: screen)
                }
                CGImageDestinationAddImage(dest, rep.cgImage!, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: hold]] as CFDictionary)
            }
            #expect(CGImageDestinationFinalize(dest))
        }

        // His chirp and hello as he arrives, both ways, on the real frame times.
        for (dark, facing) in [(false, CGFloat(1)), (true, -1)] {
            let text = T.Line.hello, tick = 1 / BirdFlight.fps
            var frames: [(SpeechBubble.Frame?, Int, Double)] = [(nil, 0, 0.5)]
            frames += SpeechBubble.chirp.map { ($0, 0, tick) }
            var at = 0
            for w in text.split(separator: " ") { at += w.count; frames.append((SpeechBubble.Frame(screen: 1), min(at, text.count), 0.11)); at += 1 }
            frames[frames.count - 1].2 = 1.6
            let url = dir.appendingPathComponent("\(stem)-chirp-\(dark ? "dark" : "light").png")
            let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, frames.count, nil)!
            CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
            for (f, shown, hold) in frames {
                let rep = Self.bitmap(cell, scale: scale) {
                    Self.drawScene(at: .zero, size: cell, dark: dark, facing: facing, text: text, shown: shown,
                                   screen: f?.screen, notes: f?.notes ?? .init())
                }
                CGImageDestinationAddImage(dest, rep.cgImage!, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: hold]] as CFDictionary)
            }
            #expect(CGImageDestinationFinalize(dest))
        }
        // The chirp's frames side by side, to look at.
        let chirpSheet = Self.bitmap(NSSize(width: cell.width * 2, height: cell.height * 3), scale: scale) {
            for (i, f) in [1, 2, 4, 5, 11, 13].map({ SpeechBubble.chirp[$0] }).enumerated() {
                NSGraphicsContext.saveGraphicsState()
                let t = NSAffineTransform(); t.translateX(by: CGFloat(i % 2) * cell.width, yBy: CGFloat(2 - i / 2) * cell.height); t.concat()
                Self.drawScene(at: .zero, size: cell, dark: i % 2 == 1, facing: i % 2 == 0 ? 1 : -1, text: T.Line.hello, shown: 0, screen: f.screen, notes: f.notes)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        try chirpSheet.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(stem)-chirp-sheet.png"))

        // The practice window waiting, after the first dictation, and at the last lesson, at 2x.
        let ps = PracticeView.size
        let said = "Testing one two, this is my first dictation."
        let states: [(T.Step, String, Bool, PracticeView.Take?)] = [
            (.listening, "", false, .listening), (.landed, said, true, .typed), (.rewound, said, false, .rewound),
            (.rewindLesson, said, true, .cancelled), (.look, said, true, nil)]
        let strip = Self.bitmap(NSSize(width: ps.width + 40, height: (ps.height + 40) * CGFloat(states.count)), scale: scale) {
            for (i, (step, words, next, take)) in states.enumerated() {
                let y = CGFloat(states.count - 1 - i) * (ps.height + 40)
                PillStyle.srgb(0xD9D6CF).setFill()
                NSRect(x: 0, y: y, width: ps.width + 40, height: ps.height + 40).fill()
                let v = PracticeView(frame: NSRect(origin: .zero, size: ps))
                v.text.string = words
                v.next.isHidden = !next
                v.next.title = step == .look ? "Finish" : "Next"
                v.picking = step == .look
                v.take = take
                v.progress = T.progress(step)
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                let img = NSImage(size: ps); img.addRepresentation(rep)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: NSRect(x: 20, y: y + 20, width: ps.width, height: ps.height), xRadius: 16, yRadius: 16).addClip()
                img.draw(in: NSRect(x: 20, y: y + 20, width: ps.width, height: ps.height))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        try strip.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(stem)-practice.png"))
    }
}
