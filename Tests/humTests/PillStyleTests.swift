import AppKit
import Testing
@testable import hum

/// The pill's look: its width for a label, the waveform's taper and motion,
/// the send wash, label contrast, and a real render of the views.
struct PillStyleTests {
    @Test func restingSize() {
        #expect(PillStyle.size == NSSize(width: 192, height: 36))
        // The bars fill the resting track and no more.
        let run = CGFloat(PillStyle.bars) * (PillStyle.barWidth + PillStyle.barGap) - PillStyle.barGap
        let track = PillStyle.size.width - PillStyle.labelX - PillStyle.rightInset
        #expect(run <= track && track - run < PillStyle.barWidth + PillStyle.barGap)
    }

    @Test(arguments: [
        // No label, or a short one: the resting width.
        (0.0, 192.0), (30, 192), (95, 192),
        // A long mic note widens it just enough, up to the cap.
        (100, 197), (165.2, 263), (400, 340),
    ] as [(CGFloat, CGFloat)])
    func width(_ label: CGFloat, _ width: CGFloat) {
        #expect(PillStyle.width(label: label) == width)
    }

    @Test func taperIsSymmetricAndEasesToTheEnds() {
        let n = 34
        let t = (0..<n).map { PillStyle.taper($0, of: n) }
        for i in 0..<n { #expect(abs(t[i] - t[n - 1 - i]) < 1e-9) }
        // Rising from the left end to full across the middle.
        for i in 1..<(n / 2) { #expect(t[i] >= t[i - 1]) }
        #expect(t[n / 2] == 1)
        #expect(t[0] > PillStyle.taperFloor && t[0] < 0.5)
        #expect(PillStyle.taper(0, of: 1) == 1)
    }

    @Test func followEasesUpAndSettlesOnSilence() {
        // The attack moves most of the way, not all at once.
        let up = PillStyle.follow(0, toward: 1)
        #expect(up > 0.5 && up < 1)
        // The release is slower, and never undershoots the target.
        let down = PillStyle.follow(1, toward: 0.2)
        #expect(down > 0.8 && down >= 0.2)
        // Silence lands exactly on zero, so the pill can go still.
        var level: Float = 1
        var frames = 0
        while level > 0 && frames < 100 { level = PillStyle.follow(level, toward: 0); frames += 1 }
        #expect(level == 0)
        #expect(frames < 40)
    }

    /// A pending send's mint is full at the band's centre, eases off evenly
    /// either side, and leaves the rest of the bars dim but still tinted.
    @Test func sendWashPeaksAtTheBand() {
        let centre = PillStyle.sendWash(0), near = PillStyle.sendWash(0.15), far = PillStyle.sendWash(0.6)
        #expect(centre.mint == 1 && centre.alpha == 1)
        #expect(near.mint < centre.mint && near.mint > far.mint)
        #expect(near.alpha < centre.alpha && near.alpha > far.alpha)
        #expect(far.mint == PillStyle.sendRest.mint && far.alpha == PillStyle.sendRest.alpha)
        #expect(PillStyle.sendWash(-0.15).mint == near.mint)
        #expect(PillStyle.sendWash(PillStyle.sendBand).alpha == PillStyle.sendRest.alpha)
    }

    /// Every label stays readable on the glass over a white or black desktop,
    /// counting the tint alone: the blur only darkens it further.
    @Test(arguments: [Indicator.Mode.recording, .armed, .ending, .micIssue, .transcribing, .nothing, .sendArmed, .copied])
    func labelContrast(_ mode: Indicator.Mode) {
        for backdrop in [NSColor.white, .black, PillStyle.srgb(0x7F7F7F)] {
            let text = PillStyle.tone(mode).text
            #expect(PillStyle.contrast(text, backdrop: backdrop) >= 4.5, "\(mode) on \(backdrop)")
            #expect(PillStyle.contrast(text, tint: PillStyle.tintHighContrast, backdrop: backdrop) >= 7)
        }
    }

    @Test func contrastMath() {
        #expect(abs(PillStyle.contrast(.white, tint: .black, backdrop: .white) - 21) < 0.01)
        #expect(abs(PillStyle.luminance(PillStyle.srgb(0x777777)) - 0.184) < 0.002)
    }

    /// The real views draw the light where it belongs, in coral, on dark glass.
    @Test @MainActor func rendersTheRecordingPill() throws {
        let render = PillRender()
        let wave = render.wave(.recording, levels: PillRender.speech(PillStyle.bars), level: 0.7)
        let rep = try #require(render.bitmap(wave, size: PillStyle.size))
        let light = try #require(rep.colorAt(x: Int(PillStyle.lightX * 2), y: Int(PillStyle.size.height))?.usingColorSpace(.sRGB))
        #expect(light.redComponent > 0.75 && light.redComponent > light.blueComponent + 0.2)
        // Between the light and the bars: graphite glass, not empty.
        let glass = try #require(rep.colorAt(x: Int(PillStyle.labelX * 2) - 6, y: 10)?.usingColorSpace(.sRGB))
        // The graphite surface has the same tint above and below the waveform.
        let lower = try #require(rep.colorAt(x: Int(PillStyle.labelX * 2) - 6, y: rep.pixelsHigh - 11)?.usingColorSpace(.sRGB))
        #expect(abs(glass.redComponent - lower.redComponent) < 0.005)
        #expect(glass.alphaComponent > 0.8 && glass.redComponent < 0.3)
        // The light is a flat dot: no glow on the glass just outside it.
        let beside = try #require(rep.colorAt(x: Int((PillStyle.lightX + PillStyle.lightRadius + 1.5) * 2),
                                              y: Int(PillStyle.size.height))?.usingColorSpace(.sRGB))
        #expect(abs(beside.redComponent - glass.redComponent) < 0.005)
        #expect(abs(beside.blueComponent - glass.blueComponent) < 0.005)
    }

    /// A pending send turns the bars mint: brightest under the band, and one
    /// even mint with Reduce Motion.
    /// A rewind draws the take in the pill's own style, not always as bars.
    @Test @MainActor func rewindFollowsTheStyle() throws {
        let render = PillRender()
        let size = NSSize(width: 460, height: PillStyle.size.height + WaveView.captionHeight)
        func pixels(_ wave: PillLook.Wave) throws -> Data {
            let back = render.rewind()
            var look = PillLook()
            look.wave = wave
            back.look = look
            let rep = try #require(render.bitmap(back, size: size))
            return try #require(rep.representation(using: .png, properties: [:]))
        }
        let bars = try pixels(.bars)
        for style in PillLook.Wave.allCases where style != .bars {
            #expect(try pixels(style) != bars, "\(style) drew as bars")
        }
    }

    @Test @MainActor func rendersTheSendSweep() throws {
        let render = PillRender()
        let levels = [Float](repeating: 1, count: PillStyle.bars)
        let step = PillStyle.barWidth + PillStyle.barGap
        // The bars as drawBars lays them out: after the decode clock, centred in what is left.
        let label = render.wave(.sendArmed, levels: levels, level: 0).labelWidth(at: render.now)
        let start = PillStyle.labelX + (label > 0 ? label + PillStyle.labelGap : 0)
        let right = PillStyle.size.width - PillStyle.rightInset
        let n = min(PillStyle.bars, Int((right - start + PillStyle.barGap) / step))
        let x0 = ((start + (right - start - (CGFloat(n) * step - PillStyle.barGap)) / 2) * 2).rounded() / 2
        func bar(_ rep: NSBitmapImageRep, _ j: Int) throws -> NSColor {
            let x = x0 + CGFloat(j) * step + PillStyle.barWidth / 2
            return try #require(rep.colorAt(x: Int(x * 2), y: Int(PillStyle.size.height))?.usingColorSpace(.sRGB))
        }
        let mid = n / 2
        let swept = try #require(render.bitmap(render.wave(.sendArmed, levels: levels, level: 0, sweep: 0.5), size: PillStyle.size))
        let under = try bar(swept, mid), away = try bar(swept, 4)
        #expect(under.greenComponent > under.redComponent + 0.25 && under.greenComponent > 0.75)
        #expect(away.greenComponent < under.greenComponent - 0.2)
        #expect(away.greenComponent > away.redComponent)

        let still = try #require(render.bitmap(render.wave(.sendArmed, levels: levels, level: 0, sweep: 0.5, reduceMotion: true),
                                               size: PillStyle.size))
        let a = try bar(still, mid), b = try bar(still, mid + 6)
        #expect(a.greenComponent > a.redComponent + 0.15)
        #expect(abs(a.greenComponent - b.greenComponent) < 0.01)
    }

    /// Opt-in: renders every state, on a light and a dark desktop, to one
    /// PNG sheet at the path in `HUM_PILL_SAMPLES`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_PILL_SAMPLES"] != nil))
    @MainActor func sampleSheet() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HUM_PILL_SAMPLES"])
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let png = try #require(PillRender().sheet())
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    /// Opt-in: every waveform style in the main states, with the corner and
    /// glass options, to one PNG sheet at the path in `HUM_PILL_STYLES`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_PILL_STYLES"] != nil))
    @MainActor func styleSheet() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HUM_PILL_STYLES"])
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        // HUM_PILL_ONLY=rewind keeps just the rows whose title has that word.
        let only = ProcessInfo.processInfo.environment["HUM_PILL_ONLY"]
        try #require(PillRender().styleSheet(only: only)).write(to: url)
    }

    /// Opt-in (`HUM_PILL_PERF`): how long one recording frame takes to draw in
    /// each style, against Bars. Prints the times; fails only past 4 ms.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_PILL_PERF"] != nil))
    @MainActor func styleDrawTime() throws {
        let render = PillRender()
        for style in PillLook.Wave.allCases {
            var look = PillLook()
            look.wave = style
            let wave = render.wave(.recording, levels: PillRender.speech(PillStyle.bars), level: 0.75, look: look)
            wave.frame = NSRect(origin: .zero, size: PillStyle.size)
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(PillStyle.size.width * 2),
                                                    pixelsHigh: Int(PillStyle.size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = PillStyle.size
            let frames = 300
            let start = Date()
            for _ in 0..<frames {
                wave.target = 0.3
                wave.tick()
                wave.cacheDisplay(in: wave.bounds, to: rep)
            }
            let ms = Date().timeIntervalSince(start) * 1000 / Double(frames)
            print("pill draw \(style.rawValue): \(String(format: "%.3f", ms)) ms a frame")
            #expect(ms < 4)
        }
    }

    /// Opt-in: a scrub back through a long take, frame by frame, to the PNG
    /// at the path in `HUM_REWIND_FRAMES`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_REWIND_FRAMES"] != nil))
    @MainActor func scrubFrames() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HUM_REWIND_FRAMES"])
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try #require(PillRender().scrubFrames()).write(to: url)
    }

    /// The words under a rewind are laid out once: scrubbing changes which
    /// are grey, not where they are, until the cut passes what is in view.
    @Test @MainActor func rewindCaptionHoldsStill() throws {
        let render = PillRender()
        let near = try #require(render.rewind(back: 0.05, text: PillRender.longText).edit?.caption)
        let lines = [0.05, 0.12, 0.2].map { back in
            render.rewind(back: back, text: PillRender.longText).edit!.line
        }
        let left: CGFloat = 16, right: CGFloat = 16 + WaveView.editTrack(460)
        #expect(near.width > right - left)
        let origins = lines.map { near.origin(line: $0, left: left, right: right, lead: WaveView.captionLead) }
        // Its end sits under the end of the take, and stays there.
        #expect(origins.allSatisfy { $0 == right - near.width })
        // Fewer words are kept the further back the line goes.
        #expect(near.kept(line: lines[0]) > near.kept(line: lines[1]))
        #expect(near.kept(line: lines[1]) > near.kept(line: lines[2]))
    }
}

/// Halftone's grid moves a whole number of dots each frame: a grid that
/// slips part of a dot shimmers and the scroll reads as slow.
/// The pill's font: any installed family, the system's when unset or missing.
@Suite(.serialized) @MainActor struct TypefaceTests {
    @Test func picksTheFamilyAndFallsBack() {
        defer { PillStyle.typeface = .init() }
        PillStyle.typeface = .init(family: "Menlo", size: 13)
        #expect(PillStyle.labelFont.familyName == "Menlo")
        #expect(PillStyle.labelFont.pointSize == 13)
        #expect(abs(KeyHints.font.pointSize - 13 * 10.5 / 11.5) < 0.01)
        PillStyle.typeface = .init(family: "No Such Font Anywhere", size: 12)
        #expect(PillStyle.labelFont.familyName == NSFont.systemFont(ofSize: 12).familyName)
        PillStyle.typeface = .init()
        #expect(PillStyle.labelFont.pointSize == 11.5)
    }

    /// A proportional family still gets digits of one width, so the clock holds still.
    @Test func digitsKeepOneWidth() {
        defer { PillStyle.typeface = .init() }
        PillStyle.typeface = .init(family: "Helvetica Neue", size: 12)
        let font = PillStyle.labelFont
        func width(_ s: String) -> CGFloat { NSAttributedString(string: s, attributes: [.font: font]).size().width }
        #expect(abs(width("1:11") - width("0:00")) < 0.01)
    }

    @Test func configClampsTheSize() throws {
        let big = try JSONDecoder().decode(Config.self, from: #"{"pillFont": "Menlo", "pillFontSize": 40}"#.data(using: .utf8)!)
        #expect(big.pillFont == "Menlo" && big.pillFontSize == 16)
        let none = try JSONDecoder().decode(Config.self, from: #"{"pillFont": ""}"#.data(using: .utf8)!)
        #expect(none.pillFont == nil && none.pillFontSize == 11.5)
    }
}

/// Every style can be named in the config file by its lowercase name.
@Suite struct WaveNameTests {
    @Test func configNamesEveryStyle() throws {
        for wave in PillLook.Wave.allCases {
            let json = #"{"pillWave": "\#(wave.rawValue)"}"#.data(using: .utf8)!
            #expect(try JSONDecoder().decode(Config.self, from: json).pillWave == wave)
        }
    }
}

/// Steps' LED rows: a quiet syllable lights the first row on both sides, the loudest fills all three.
@Suite struct StepsMeterTests {
    @Test func rowsLightByLevel() {
        #expect(WaveView.ledLit(0, row: 1, of: 3) == 0)
        #expect(WaveView.ledLit(0.2, row: 1, of: 3) == 1)
        #expect(WaveView.ledLit(0.2, row: 2, of: 3) == 0)
        #expect(WaveView.ledLit(0.5, row: 2, of: 3) == 1)
        #expect(WaveView.ledLit(0.5, row: 3, of: 3) == 0)
        #expect(WaveView.ledLit(1, row: 3, of: 3) == 1)
        // A short ramp, not a jump, at a threshold.
        #expect(WaveView.ledLit(0.35, row: 2, of: 3) == 0.5)
    }
}

struct HalftoneGridTests {
    @Test func scrollStepIsWholeDots() {
        let dots = (PillStyle.barWidth + PillStyle.barGap) / WaveView.halftonePitch
        #expect(abs(dots - dots.rounded()) < 1e-9)
    }
}

/// With Reduce Motion a decode does not sweep; only its clock moves.
struct PillMotionTests {
    /// With Reduce Motion the waveform holds still, but the decode's clock
    /// still counts its hundredths.
    @Test(arguments: [0.0, 0.4, 2.7])
    func decodeClockCountsUnderReduceMotion(_ elapsed: TimeInterval) {
        #expect(PillClock.tick(.transcribing, elapsed: elapsed, moving: true, remaining: nil, reduceMotion: true) == .frames)
    }

    /// Recording still follows the voice: its waveform is the point.
    @Test func recordingStillMoves() {
        #expect(PillClock.tick(.recording, elapsed: 0, moving: true, remaining: nil, reduceMotion: true) == .frames)
        #expect(PillClock.tick(.transcribing, elapsed: 1, moving: true, remaining: nil, reduceMotion: false) == .frames)
    }

    @Test @MainActor func stillDecodeDoesNotTick() {
        let wave = WaveView()
        wave.mode = .transcribing
        wave.reduceMotion = true
        #expect(!wave.moving)
        #expect(!wave.tick())
        wave.reduceMotion = false
        #expect(wave.moving)
        #expect(wave.tick())
    }

    /// A pending send sweeps, except with Reduce Motion, where it holds still.
    @Test @MainActor func sendSweepsUnlessMotionIsReduced() {
        #expect(PillClock.tick(.sendArmed, elapsed: 0, moving: true, remaining: nil, reduceMotion: false) == .frames)
        #expect(PillClock.tick(.sendArmed, elapsed: 0, moving: false, remaining: nil, reduceMotion: true) == .idle)
        let wave = WaveView()
        wave.mode = .sendArmed
        wave.reduceMotion = true
        #expect(!wave.moving)
        #expect(!wave.tick())
        wave.reduceMotion = false
        #expect(wave.moving)
        #expect(wave.tick())
        // One pass takes about a third of a second, inside the send's grace.
        let frames = (PillClock.sendEnd - PillClock.sendStart) / PillClock.sendStep
        #expect(Double(frames) * PillClock.frame < 0.5)
    }

    /// Only a label too long for the resting pill widens it.
    @Test @MainActor func labelWidth() {
        let wave = WaveView()
        let now = Date()
        // A recording's timer fits the resting pill, even past ten minutes.
        wave.mode = .recording
        wave.takeStart = now.addingTimeInterval(-14)
        #expect(wave.labelWidth(at: now) > 0)
        #expect(PillStyle.width(label: wave.labelWidth(at: now)) == PillStyle.size.width)
        wave.takeStart = now.addingTimeInterval(-600)
        #expect(PillStyle.width(label: wave.labelWidth(at: now)) == PillStyle.size.width)
        // A send armed keeps the decode clock, and it fits too.
        wave.mode = .sendArmed
        #expect(wave.labelWidth(at: now) > 0)
        #expect(PillStyle.width(label: wave.labelWidth(at: now)) == PillStyle.size.width)
        wave.mode = .armed
        #expect(wave.labelWidth(at: now) == PillStyle.keycap.width)
        for mode in [Indicator.Mode.armed, .nothing, .copied] {
            wave.mode = mode
            #expect(PillStyle.width(label: wave.labelWidth(at: now)) == PillStyle.size.width, "\(mode)")
        }
        wave.mode = .micIssue
        wave.note = "Using External USB Microphone"
        #expect(PillStyle.width(label: wave.labelWidth(at: now)) > PillStyle.size.width)
    }
}

/// Renders the production pill views offscreen from generated levels: no
/// microphone, no recordings, no screenshots.
@MainActor
struct PillRender {
    /// A fixed clock, so every render is identical.
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Speech-like levels, oldest first: syllables with a breath in the middle.
    static func speech(_ count: Int) -> [Float] {
        (0..<count).map { i in
            let x = Float(i)
            let syllable = abs(sin(x * 0.62)) * (0.62 + 0.38 * sin(x * 0.19 + 1.3))
            let breath: Float = (11...13).contains(i % 24) ? 0.15 : 1
            return min(1, 0.08 + 0.88 * syllable * breath)
        }
    }

    func wave(_ mode: Indicator.Mode, levels: [Float], level: Float, elapsed: TimeInterval = 1,
              remaining: TimeInterval? = nil, note: String? = nil, sweep: CGFloat? = nil,
              reduceMotion: Bool = false, look: PillLook = .bars) -> WaveView {
        let wave = WaveView()
        wave.look = look
        wave.mode = mode
        wave.reduceMotion = reduceMotion
        wave.frozenNow = now
        wave.since = now.addingTimeInterval(-elapsed)
        wave.endsAt = remaining.map { now.addingTimeInterval($0) }
        wave.note = note
        wave.preview(levels: levels, level: level, sweep: sweep)
        return wave
    }

    /// The pill as the panel holds it, at 2x, its blur stood in for.
    func bitmap(_ wave: WaveView, size: NSSize) -> NSBitmapImageRep? {
        let surface = PillSurface(frame: NSRect(origin: .zero, size: size), wave: wave, standIn: true)
        surface.look = wave.look
        surface.appearance = NSAppearance(named: .darkAqua)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        surface.cacheDisplay(in: surface.bounds, to: rep)
        return rep
    }

    /// A scrub back through a long take, a frame every few points, top to
    /// bottom: the caption should hold still, then glide.
    func scrubFrames(_ count: Int = 16) -> Data? {
        let size = NSSize(width: 460, height: PillStyle.size.height + WaveView.captionHeight), gap: CGFloat = 8
        let sheet = NSSize(width: size.width + 40, height: CGFloat(count) * (size.height + gap) + 40 - gap)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheet.width * 2), pixelsHigh: Int(sheet.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = sheet
        let frames = (0..<count).compactMap { i in
            bitmap(rewind(back: 0.92 * CGFloat(i) / CGFloat(count - 1), text: PillRender.longText), size: size)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: 2, y: 2)
        defer { NSGraphicsContext.restoreGraphicsState() }
        PillStyle.srgb(0x2A2A2E).setFill()
        NSRect(origin: .zero, size: sheet).fill()
        for (i, frame) in frames.enumerated() {
            frame.draw(in: NSRect(x: 20, y: sheet.height - 20 - size.height - CGFloat(i) * (size.height + gap),
                                  width: size.width, height: size.height))
        }
        context.flushGraphics()
        return rep.representation(using: .png, properties: [:])
    }

    nonisolated static let shortText = "so the draft goes out after lunch and then we read it through together before Friday"
    nonisolated static let longText = "so the draft goes out after lunch and then we read it through together before Friday "
        + "and if anything is still unclear by then we push the review to Monday morning instead"

    /// A rewind of a generated take, the line pulled back by `back` of it.
    func rewind(back: CGFloat = 0.3, text: String = PillRender.shortText) -> WaveView {
        let rate = Int(Recorder.targetRate)
        var seed: UInt32 = 7
        // Words of tone shaped like syllables, short gaps between and two real pauses.
        let plan: [(Double, Bool)] = [(0.3, false), (1.4, true), (0.12, false), (0.9, true), (0.45, false),
                                      (1.6, true), (0.1, false), (0.8, true), (0.5, false), (1.1, true), (0.25, false)]
        var pcm: [Float] = []
        for (seconds, voiced) in plan {
            let n = Int(seconds * Double(rate))
            for i in 0..<n {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = (Float(seed >> 8) / Float(1 << 24) - 0.5) * 0.002
                guard voiced else { pcm.append(noise); continue }
                let t = Float(i) / Float(rate)
                let syllables = 0.55 + 0.45 * sin(t * 2 * .pi * 3.2)
                let edge = min(1, Float(min(i, n - i)) / Float(rate / 20))
                pcm.append(noise + 0.25 * syllables * edge * sin(t * 2 * .pi * 180))
            }
        }
        let wave = WaveView()
        wave.mode = .recording
        wave.frozenNow = now
        var edit = WaveView.Edit(pcm, stops: Rewind.stops(pcm, rate: rate), bars: WaveView.editBars(460))
        let track = WaveView.editTrack(460)
        edit.scrub(-back * track, width: track)
        edit.words = Rewind.place([(0..<pcm.count, text)], in: pcm, rate: rate)
        wave.edit = edit
        return wave
    }

    /// HUM_REWIND=/tmp/dir swift test --filter rewindOpening
    /// Over the bird, a rewind opening: the live waveform zooming out into the
    /// whole take, as frames at 2x (closing runs the same frames backwards).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_REWIND"] != nil))
    @MainActor func rewindOpening() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_REWIND"]!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let w: CGFloat = 460, h = PillStyle.size.height + WaveView.captionHeight
        let liveW = Indicator.bareWidth
        let times: [Double] = [0, 0.06, 0.12, 0.18, 0.24, 0.3, 0.36]
        for wave in [PillLook.Wave.bars, .mosaic] {
            let frames = NSImage(size: NSSize(width: w + 20, height: (h + 10) * CGFloat(times.count)))
            frames.lockFocus()
            PillStyle.srgb(0xFBF7EC).setFill()
            NSRect(origin: .zero, size: frames.size).fill()
            for (i, t) in times.enumerated() {
                let v = rewind(back: 0)
                var look = PillLook(); look.wave = wave
                v.look = look
                v.bare = true
                v.bareInk = NSColor(calibratedRed: 0.114, green: 0.114, blue: 0.122, alpha: 1)
                v.frozenNow = nil
                v.frame = NSRect(x: 0, y: 0, width: w, height: h)
                v.morphLive = NSRect(x: (w - liveW) / 2, y: h - PillStyle.size.height, width: liveW, height: PillStyle.size.height)
                var e = v.edit!
                e.openedAt = Date().addingTimeInterval(-t)
                e.wordsAt = Date().addingTimeInterval(-10)
                v.edit = e
                let img = NSImage(size: v.bounds.size, flipped: false) { r in v.draw(r); return true }
                img.draw(in: NSRect(x: 10, y: frames.size.height - CGFloat(i + 1) * (h + 10), width: w, height: h))
            }
            frames.unlockFocus()
            let rep = NSBitmapImageRep(data: frames.tiffRepresentation!)!
            try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("rewind-\(wave.rawValue).png"))
        }
    }

    struct Sample {
        let title: String
        let wave: WaveView
        var height: CGFloat = PillStyle.size.height
        var width: CGFloat?
    }

    func samples() -> [Sample] {
        let speech = PillRender.speech(PillStyle.bars)
        let quiet = speech.map { $0 * 0.35 }
        let note = "Using External Microphone"
        let mic = wave(.micIssue, levels: [Float](repeating: 0, count: 6) + quiet.prefix(8), level: 0, note: note)
        return [
            Sample(title: "Recording", wave: wave(.recording, levels: speech, level: 0.75)),
            Sample(title: "Escape armed", wave: wave(.armed, levels: speech, level: 0.45)),
            Sample(title: "Countdown", wave: wave(.ending, levels: speech, level: 0.6, remaining: 27.6)),
            Sample(title: "Mic issue", wave: mic, width: PillStyle.width(label: mic.labelWidth(at: now))),
            Sample(title: "Processing", wave: wave(.transcribing, levels: speech, level: 0, elapsed: 2.4, sweep: 0.42)),
            Sample(title: "Too quiet", wave: wave(.nothing, levels: [], level: 0)),
            Sample(title: "Send pending", wave: wave(.sendArmed, levels: speech, level: 0, sweep: 0.45)),
            Sample(title: "Send, Reduce Motion", wave: wave(.sendArmed, levels: speech, level: 0, reduceMotion: true)),
            Sample(title: "Pasted, filling", wave: wave(.pasted, levels: speech, level: 0, elapsed: PillClock.fillIn / 2)),
            Sample(title: "Pasted", wave: wave(.pasted, levels: speech, level: 0, elapsed: 1)),
            Sample(title: "Sent", wave: wave(.sent, levels: speech, level: 0, elapsed: 1)),
            Sample(title: "Copied", wave: wave(.copied, levels: speech, level: 0)),
            Sample(title: "Rewind", wave: rewind(), height: PillStyle.size.height + WaveView.captionHeight, width: 460),
        ]
    }

    /// Each waveform style recording, decoding, sending and copied, then the
    /// corner and glass options, on a light and a dark desktop.
    func styleSheet(only: String? = nil) -> Data? {
        let speech = PillRender.speech(PillStyle.bars)
        var rows: [Sample] = []
        for style in PillLook.Wave.allCases {
            var look = PillLook()
            look.wave = style
            rows.append(Sample(title: "\(style.title) · recording", wave: wave(.recording, levels: speech, level: 0.75, look: look)))
            rows.append(Sample(title: "\(style.title) · decoding", wave: wave(.transcribing, levels: speech, level: 0, elapsed: 2.4, sweep: 0.42, look: look)))
            rows.append(Sample(title: "\(style.title) · sending", wave: wave(.sendArmed, levels: speech, level: 0, sweep: 0.45, look: look)))
            let copied = wave(.copied, levels: speech, level: 0, look: look)
            rows.append(Sample(title: "\(style.title) · copied", wave: copied, width: PillStyle.width(label: copied.labelWidth(at: now))))
            rows.append(Sample(title: "\(style.title) · silent", wave: wave(.recording, levels: [], level: 0, look: look)))
            let back = rewind()
            back.look = look
            rows.append(Sample(title: "\(style.title) · rewind", wave: back, height: PillStyle.size.height + WaveView.captionHeight, width: 460))
        }
        for corners in PillLook.Corners.allCases {
            var look = PillLook()
            look.wave = .halftone
            look.corners = corners
            rows.append(Sample(title: "Corners · \(corners.title)", wave: wave(.recording, levels: speech, level: 0.75, look: look)))
        }
        var clear = PillLook()
        clear.transparency = 70
        rows.append(Sample(title: "Glass · 70%", wave: wave(.recording, levels: speech, level: 0.75, look: clear)))
        var solid = PillLook()
        solid.transparent = false
        solid.colors.background = "#2B2440"
        solid.colors.waveform = "#FFD9A0"
        rows.append(Sample(title: "Solid · custom", wave: wave(.recording, levels: speech, level: 0.75, look: solid)))
        return sheet(only.map { word in rows.filter { $0.title.lowercased().contains(word) } } ?? rows)
    }

    /// Every state on a light and a dark desktop, as PNG data.
    func sheet() -> Data? { sheet(samples()) }

    func sheet(_ rows: [Sample]) -> Data? {
        let margin: CGFloat = 40, titleWidth: CGFloat = 130, pane: CGFloat = 540, gutter: CGFloat = 20
        let header: CGFloat = 104, rowGap: CGFloat = 26
        let rowHeights = rows.map { $0.height + rowGap }
        let size = NSSize(width: margin * 2 + titleWidth + pane * 2 + gutter,
                          height: header + rowHeights.reduce(0, +) + margin)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: 2, y: 2)
        defer { NSGraphicsContext.restoreGraphicsState() }

        PillStyle.srgb(0xF7F7F8).setFill()
        NSRect(origin: .zero, size: size).fill()
        text("Hum pill", size: 17, weight: .semibold, color: PillStyle.srgb(0x1D1D1F))
            .draw(at: NSPoint(x: margin, y: size.height - 44))
        text("Production views rendered offscreen from generated levels. The HUD blur is approximated.",
             size: 11.5, weight: .regular, color: PillStyle.srgb(0x6E6E73))
            .draw(at: NSPoint(x: margin, y: size.height - 62))

        let top = size.height - header
        let panes = [(NSRect(x: margin + titleWidth, y: margin, width: pane, height: top - margin), true),
                     (NSRect(x: margin + titleWidth + pane + gutter, y: margin, width: pane, height: top - margin), false)]
        for (rect, light) in panes {
            backdrop(rect, light: light)
            text(light ? "Light desktop" : "Dark desktop", size: 11, weight: .medium, color: PillStyle.srgb(0x86868B))
                .draw(at: NSPoint(x: rect.minX + 2, y: top + 6))
        }

        var y = top
        for row in rows {
            y -= row.height + rowGap
            let rowMid = y + (row.height + rowGap) / 2
            let title = text(row.title, size: 12, weight: .medium, color: PillStyle.srgb(0x3A3A3C))
            title.draw(at: NSPoint(x: margin, y: rowMid - title.size().height / 2))
            let pillSize = NSSize(width: row.width ?? PillStyle.size.width, height: row.height)
            guard let pill = bitmap(row.wave, size: pillSize) else { continue }
            for (rect, _) in panes {
                let frame = NSRect(x: (rect.midX - pillSize.width / 2).rounded(), y: (rowMid - pillSize.height / 2).rounded(),
                                   width: pillSize.width, height: pillSize.height)
                pill.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            }
        }
        context.flushGraphics()
        return rep.representation(using: .png, properties: [:])
    }

    /// A desktop to set the pill on: a pale document, or a dark wallpaper,
    /// each with some shapes behind so the glass has something to sit over.
    private func backdrop(_ rect: NSRect, light: Bool) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let colors = light ? [PillStyle.srgb(0xFDFCFA), PillStyle.srgb(0xE9EDF2)]
            : [PillStyle.srgb(0x2A3142), PillStyle.srgb(0x0F1218)]
        NSGradient(colors: colors)?.draw(in: rect, angle: -70)
        // Text-like lines, so the pill reads against busy content too.
        let ink = light ? NSColor(white: 0, alpha: 0.07) : NSColor(white: 1, alpha: 0.06)
        ink.setFill()
        var lineY = rect.maxY - 30
        var i = 0
        while lineY > rect.minY + 20 {
            let w = rect.width - 60 - CGFloat((i * 37) % 140)
            NSBezierPath(roundedRect: NSRect(x: rect.minX + 30, y: lineY, width: w, height: 7), xRadius: 3.5, yRadius: 3.5).fill()
            lineY -= 19
            i += 1
        }
        // A soft colour field, as a wallpaper or a photo would give.
        let glow = light ? PillStyle.srgb(0x7FB2FF, 0.22) : PillStyle.srgb(0xFF7A59, 0.18)
        NSGradient(starting: glow, ending: glow.withAlphaComponent(0))?
            .draw(fromCenter: NSPoint(x: rect.maxX - 120, y: rect.minY + 110), radius: 0,
                  toCenter: NSPoint(x: rect.maxX - 120, y: rect.minY + 110), radius: 260, options: [])
        NSGraphicsContext.restoreGraphicsState()
        (light ? NSColor(white: 0, alpha: 0.08) : NSColor(white: 0, alpha: 0.3)).setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }

    private func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }
}

/// Settings › Appearance: the pill's look, read from the config file.
struct PillLookTests {
    private func config(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    /// With nothing set: mosaic, capsule, 30% glass over the pill's own colour.
    @Test func defaultsAreMosaicAtThirtyPercent() throws {
        let look = PillLook(try config("{}"))
        #expect(look == PillLook())
        #expect(look.wave == .mosaic && look.corners == .capsule && look.transparent && look.transparency == 30)
        let tint = try #require(look.tint.usingColorSpace(.sRGB)), old = try #require(PillStyle.tint.withAlphaComponent(0.70).usingColorSpace(.sRGB))
        for (a, b) in [(tint.redComponent, old.redComponent), (tint.greenComponent, old.greenComponent),
                       (tint.blueComponent, old.blueComponent), (tint.alphaComponent, old.alphaComponent)] {
            #expect(abs(a - b) < 0.001)
        }
        #expect(PillStyle.tone(.recording, look).light == PillStyle.coral)
        #expect(PillLook.Corners.capsule.radius(PillStyle.size.height) == PillStyle.size.height / 2)
        // A rewind's taller pill stays a rounded rectangle.
        #expect(PillLook.Corners.capsule.radius(80) == PillStyle.size.height / 2)
    }

    @Test func readsTheKeys() throws {
        let c = try config(##"{"pillWave": "halftone", "pillCorners": "square", "pillTransparent": false, "pillTransparency": 50,"##
            + ##" "pillColors": {"waveform": "#FFD9A0", "recording": "nope"}, "appearance": "dark", "appIcon": "night"}"##)
        let look = PillLook(c)
        #expect(look.wave == .halftone && look.corners == .square && !look.transparent)
        #expect(look.tint.alphaComponent == 1)
        #expect(PillLook.hex(look.colors.color(\.waveform)) == "#FFD9A0")
        // A colour that does not parse keeps its default.
        #expect(PillLook.hex(look.colors.color(\.recording)) == PillLook.hex(PillStyle.coral))
        #expect(c.appearance == .dark && c.appIcon == .night)
    }

    /// An unknown style or a stray amount never costs the rest of the config.
    @Test func badValuesFallBack() throws {
        let c = try config(#"{"pillWave": "sparkles", "pillCorners": 3, "pillTransparency": 400, "sounds": false}"#)
        #expect(c.pillWave == .mosaic && c.pillCorners == .capsule && !c.sounds)
        #expect(PillLook(c).transparency == PillLook.transparencyRange.upperBound)
    }

    @Test func hexRoundTrips() {
        #expect(PillLook.color(hex: "#1a1a1e").map(PillLook.hex) == "#1A1A1E")
        #expect(PillLook.color(hex: "1A1A1E") != nil)
        #expect(PillLook.color(hex: "#12345") == nil)
    }

    /// The strip styles key their texture to the column, so it scrolls rather than flickers.
    @Test func noiseIsRepeatable() {
        #expect(WaveView.noise(42, 1) == WaveView.noise(42, 1))
        #expect(WaveView.noise(42, 1) != WaveView.noise(43, 1))
        #expect((0..<200).map { WaveView.noise($0, 7) }.allSatisfy { $0 >= 0 && $0 < 1 })
    }
}

extension PillLook {
    /// The pill as it was before the waveform could change: the geometry tests measure bars.
    static var bars: PillLook {
        var look = PillLook()
        look.wave = .bars
        return look
    }
}

@Suite struct SilkLiftTests {
    /// How many pixel rows the wave inks at a steady `level`, at 2x.
    @MainActor static func inkedRows(_ level: Float) -> Int {
        var look = PillLook()
        look.wave = .silk
        let render = PillRender()
        let wave = render.wave(.recording, levels: Array(repeating: level, count: PillStyle.bars), level: level, look: look)
        guard let rep = render.bitmap(wave, size: PillStyle.size) else { return 0 }
        let x = rep.pixelsWide / 2 + 40
        var rows = 0
        for y in 0..<rep.pixelsHigh {
            var lit = false
            for dx in -30...30 {
                if let c = rep.colorAt(x: x + dx, y: y)?.usingColorSpace(.sRGB), c.redComponent + c.greenComponent + c.blueComponent > 1.2 { lit = true; break }
            }
            if lit { rows += 1 }
        }
        return rows
    }

    /// Middling speech rises 1.35× what it did (16 rows at 2x before), and
    /// loud speech stops at the same edge rather than past it.
    @Test @MainActor func speechRisesHigherButNotPastTheEdge() {
        let quiet = Self.inkedRows(0.3), middle = Self.inkedRows(0.5), loud = Self.inkedRows(1)
        #expect(quiet < middle && middle < loud)
        #expect(middle >= 20)
        #expect(loud <= 32)
    }
}

@Suite struct MosaicTests {
    static func stones(_ level: CGFloat) -> [WaveView.Stone] {
        WaveView.mosaic(range: 0...40, shift: 0, mid: 18, half: 11, right: 400, level: { _ in level }, taper: { _ in 1 })
    }

    /// Off any grid: pieces of more than one width, stacks that start at
    /// different heights, and nothing drawn past the pill's band.
    @Test func stonesAreIrregular() {
        let loud = Self.stones(0.8)
        let widths = Set(loud.map { Int(($0.corners[1].x - $0.corners[0].x).rounded()) })
        #expect(widths.count >= 2)
        let bottoms = Set(loud.map { Int(($0.corners[0].y * 4).rounded()) })
        #expect(bottoms.count > 10)
        #expect(loud.allSatisfy { $0.corners.allSatisfy { $0.y >= 18 - 11 - 0.5 && $0.y <= 18 + 11 + 0.5 } })
    }

    /// Silence leaves one dim stone a piece; speech stacks more, the louder the more.
    @Test func louderStacksMore() {
        let quiet = Self.stones(0), middle = Self.stones(0.4), loud = Self.stones(0.9)
        #expect(quiet.allSatisfy { $0.shade == 0.3 })
        #expect(quiet.count < middle.count && middle.count < loud.count)
    }

    /// The same column lays the same stones wherever the strip starts, so
    /// they travel with the wave instead of reshuffling.
    @Test func stonesHoldAsTheyScroll() {
        let a = WaveView.mosaic(range: 0...30, shift: 0, mid: 18, half: 11, right: 400, level: { _ in 0.7 }, taper: { _ in 1 })
        let b = WaveView.mosaic(range: 5...30, shift: 0, mid: 18, half: 11, right: 400, level: { _ in 0.7 }, taper: { _ in 1 })
        let tail = { (s: [WaveView.Stone]) in s.filter { $0.x > 60 }.map { $0.corners } }
        #expect(tail(a) == tail(b))
    }
}
