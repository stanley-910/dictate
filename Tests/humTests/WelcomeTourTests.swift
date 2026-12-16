import AppKit
import Testing
@testable import hum

/// Gaz's tour: the steps it walks and what he says.
struct WelcomeTourTests {
    typealias T = WelcomeTour
    static let key = "⌃ Space"

    /// Walking the happy path: hello, a dictation, a cancel, the rewind, goodbye.
    @Test func happyPath() {
        var step = T.Step.hello
        var said: [String] = []
        for e in [T.Event.helloSaid, .started, .delivered, .next, .started, .cancelled, .next] {
            let (s, line) = T.after(step, e, key: Self.key)
            step = s
            if let line { said.append(line) }
        }
        #expect(step == .goodbye)
        #expect(said == [T.Line.yourTurn(Self.key), T.Line.listening(Self.key), T.Line.landed, T.Line.cancelLesson,
                         T.Line.cancelDone, T.Line.goodbye])
    }

    @Test func offThePath() {
        // Nothing heard goes back to trying, and says so.
        #expect(T.after(.listening, .nothingHeard, key: Self.key) == (.yourTurn, T.Line.nothingHeard))
        // A paste in the cancel lesson is fine; it asks again.
        #expect(T.after(.cancelLesson, .delivered, key: Self.key) == (.cancelLesson, T.Line.thatWorksToo))
        // Skip from anywhere ends it; nothing after goodbye.
        for s in [T.Step.hello, .yourTurn, .listening, .landed, .cancelLesson, .rewindLesson] {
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
        let short = SpeechBubble.size(for: T.Line.hello), long = SpeechBubble.size(for: T.Line.cancelDone)
        #expect(short.width <= SpeechBubble.maxTextWidth + 2 * SpeechBubble.padding.width)
        #expect(long.height > short.height)
        // On the beak's side either way.
        let bird = NSRect(x: 500, y: 300, width: 120, height: 100)
        #expect(SpeechBubble.origin(bird: bird, size: short, facing: 1).x > bird.midX)
        #expect(SpeechBubble.origin(bird: bird, size: short, facing: -1).x + short.width < bird.midX)
    }

    /// Gaz and his bubble over the practice window, to look at:
    /// HUM_TOUR=/tmp/tour.png swift test --filter tourRender
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_TOUR"] != nil))
    @MainActor func tourRender() throws {
        let size = NSSize(width: 560, height: 300), scale: CGFloat = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (row, facing) in [CGFloat(-1), 1].enumerated() {
            let y0 = CGFloat(row) * size.height
            NSColor(calibratedRed: 0.93, green: 0.92, blue: 0.9, alpha: 1).setFill()
            NSRect(x: 0, y: y0 * scale, width: size.width * scale, height: size.height * scale).fill()
            // The practice window.
            let win = NSRect(x: facing < 0 ? 170 : 30, y: y0 + 30, width: 380, height: 168)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: win.minX * scale, y: win.minY * scale, width: win.width * scale, height: win.height * scale), xRadius: 20, yRadius: 20).fill()
            let home = CGPoint(x: facing < 0 ? win.maxX - 46 : win.minX + 46, y: win.maxY + RecordingBird.footprint.height / 2 - 6)
            let origin = RecordingBird.windowOrigin(for: home)
            let birdFrame = NSRect(origin: origin, size: BirdView.size)
            let b = BirdView(frame: NSRect(origin: .zero, size: BirdView.size))
            b.white = false
            for _ in 0..<10 { b.show(phi: 0, amp: 0, face: facing, heart: 1.1, waves: [], clock: "") }
            NSImage(size: BirdView.size, flipped: true) { r in b.draw(r); return true }
                .draw(in: NSRect(x: birdFrame.minX * scale, y: birdFrame.minY * scale, width: birdFrame.width * scale, height: birdFrame.height * scale))
            let text = row == 0 ? T.Line.hello : T.Line.yourTurn(Self.key)
            let bs = SpeechBubble.size(for: text)
            let bo = SpeechBubble.origin(bird: birdFrame, size: bs, facing: facing)
            let v = BubbleView(frame: NSRect(origin: .zero, size: bs))
            v.text = text; v.shown = text.count; v.tailLeft = facing > 0
            NSImage(size: bs, flipped: false) { r in v.draw(r); return true }
                .draw(in: NSRect(x: bo.x * scale, y: bo.y * scale, width: bs.width * scale, height: bs.height * scale))
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_TOUR"]!))
    }
}
