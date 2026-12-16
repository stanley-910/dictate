import Foundation
import Testing
import TranscribeCpp
@testable import hum

/// A rewind against the real model, with speech from `say`: record a phrase,
/// cut just before a word the way the user would, say a replacement, and
/// check the word is not in the text twice. Set HUM_REWIND_REPRO to run.
struct RewindReproTests {
    static let rate = 16_000

    /// The recording as it arrives, cut back as `Recorder.remove` does. Any thread.
    final class Take: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer: [Float] = []
        private var cuts = 0
        func append(_ pcm: [Float]) { lock.lock(); buffer += pcm; lock.unlock() }
        func remove(_ range: Range<Int>) { lock.lock(); buffer.removeSubrange(range.clamped(to: 0..<buffer.count)); cuts += 1; lock.unlock() }
        var all: [Float] { lock.lock(); defer { lock.unlock() }; return buffer }
        var audio: LiveAudio {
            LiveAudio(count: { self.lock.lock(); defer { self.lock.unlock() }; return self.buffer.count },
                      read: { r in self.lock.lock(); defer { self.lock.unlock() }; return Array(self.buffer[r.clamped(to: 0..<self.buffer.count)]) },
                      cuts: { self.lock.lock(); defer { self.lock.unlock() }; return self.cuts })
        }
    }

    static func speech(_ text: String) throws -> [Float] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hum-rewind-repro", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(abs(text.hashValue)).aiff")
        if !FileManager.default.fileExists(atPath: url.path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", "Samantha", "-o", url.path, text]
            try p.run(); p.waitUntilExit()
        }
        // A mic never gives digital silence: a little room under everything.
        return try Wav.readMono16k(url).map { $0 + Float.random(in: -0.001...0.001) }
    }

    static func room(_ seconds: Double) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { _ in Float.random(in: -0.001...0.001) }
    }

    /// Where each word starts and ends in `pcm`, by the model's own timings: the truth to aim at.
    static func truth(_ pcm: [Float], session: Session) throws -> [(text: String, range: Range<Int>)] {
        var options = RunOptions()
        options.timestamps = .word
        let result = try session.run(pcm, options: options)
        return result.words.compactMap { w in
            let t = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            return (t, Int(Double(w.t0Ms) * 16)..<Int(Double(w.t1Ms) * 16))
        }
    }

    struct Case {
        let said: String
        /// Which word (0-based) the user cuts back to, just before it.
        let word: Int
        let replacement: String
    }

    static let cases: [Case] = [
        Case(said: "We spent the whole afternoon on the editing", word: 7, replacement: "editing of the second chapter."),
        Case(said: "I was right on the margin of when I said both", word: 10, replacement: "just to be clear."),
        Case(said: "I think that we should just", word: 5, replacement: "wait until Friday."),
        Case(said: "I think that we should [[slnc 500]] just", word: 5, replacement: "wait until Friday."),
        Case(said: "The report needs more editing", word: 4, replacement: "editing before Monday."),
        Case(said: "We could keep both [[slnc 400]] of them", word: 3, replacement: "one of them."),
        Case(said: "Let me say both", word: 3, replacement: "just this."),
        Case(said: "This is a longer take so that a piece is decoded while it records. [[slnc 700]] It goes on for a while, and then I cut back to the editing", word: 27, replacement: "editing of the second chapter."),
    ]

    /// `twice`: as `justGrey`, then after the replacement a second rewind, with no
    /// caption yet, cuts 50 ms earlier, and "again" is said.
    enum Aim: String, CaseIterable { case justGrey, wordStart, early30, late30, noCaption, twice }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_REWIND_REPRO"] != nil))
    func repro() throws {
        let config = Config.load()
        let model = try Model(path: config.modelURL.path, options: ModelOptions(backend: .auto))
        let session = try model.session()
        let transcriber = Transcriber(config: config)
        var report: [String] = []
        var dupes = 0
        let only = ProcessInfo.processInfo.environment["HUM_REWIND_CASE"].flatMap(Int.init)
        for (n, c) in Self.cases.enumerated() where only == nil || only == n {
            let said = try Self.speech(c.said) + Self.room(0.4)
            let replacement = try Self.speech(c.replacement)
            // The model's word timings, when it has them, only to aim the line at a word's real start.
            // Without them only `justGrey` runs: it aims by the caption, as the user does.
            let words = (try? Self.truth(said, session: session)) ?? []
            let spoken = c.said.split(separator: " ").filter { !$0.hasPrefix("[[") && !$0.hasSuffix("]]") }.map(String.init)
            let target = c.word < words.count ? words[c.word] : (text: spoken[min(c.word, spoken.count - 1)], range: 0..<0)
            if words.isEmpty { report.append("[note] \(c.said): no word timings; only justGrey runs") }
            for aim in Aim.allCases where (only == nil || aim == .justGrey) && (!words.isEmpty || aim == .justGrey || aim == .twice) {
                let take = Take()
                transcriber.hold()
                let live = transcriber.begin(take.audio)
                take.append(Self.room(0.3) + said)
                let lead = Int(0.3 * Double(Self.rate))
                // Pieces decode while it records.
                Thread.sleep(forTimeInterval: said.count > 8 * Self.rate ? 4 : 1.5)
                // The rewind opens.
                let pcm = take.all
                let end = pcm.count
                var edit = WaveView.Edit(pcm, stops: Rewind.stops(pcm, rate: Self.rate), bars: 200)
                let done = DispatchSemaphore(value: 0)
                var caption: [Rewind.Word] = []
                var trustFrom: Int?
                live.preview(upTo: end) { spans, t in
                    trustFrom = t
                    caption = Rewind.place(spans, in: pcm, rate: Self.rate)
                    done.signal()
                }
                done.wait()
                if aim != .noCaption { edit.trustFrom = trustFrom; edit.words = caption }
                let start = lead + target.range.lowerBound
                func moveLine(to sample: Int) {
                    let target = CGFloat(sample) / CGFloat(end)
                    edit.scrub((target - edit.position) * 1000, width: 1000)
                }
                switch aim {
                case .wordStart, .noCaption: moveLine(to: start)
                case .early30: moveLine(to: start - 480)
                case .late30: moveLine(to: start + 480)
                case .justGrey, .twice:
                    // Back from the end, a little at a time, until the target word greys.
                    // The target must be in the caption, as the last word heard like it.
                    guard let want = caption.lastIndex(where: { $0.text.lowercased().hasPrefix(target.text.lowercased().prefix(3)) }) else {
                        report.append("[MISS] \(c.said) | \(aim.rawValue): \"\(target.text)\" not in the caption")
                        dupes += 1; live.stop(); transcriber.release(); continue
                    }
                    var s = end
                    while s > 0 {
                        moveLine(to: s)
                        if edit.keptWords <= want { break }
                        s -= 80
                    }
                }
                let cut = edit.cut, kept = edit.keptWords
                if aim == .justGrey || aim == .twice, !(cut < end && kept < caption.count) {
                    report.append("[MISS] \(c.said) | \(aim.rawValue): the target never greyed")
                    dupes += 1; live.stop(); transcriber.release(); continue
                }
                // Recording goes on while the rewind is open, then the cut is applied.
                take.append(Self.room(1.2))
                take.remove(cut..<end)
                live.rewind(to: cut, keeping: edit.keptText)
                take.append(Self.room(0.3))
                Thread.sleep(forTimeInterval: 0.3)
                take.append(replacement + Self.room(0.8))
                Thread.sleep(forTimeInterval: 1.2)
                var second: Int?
                if aim == .twice {
                    let end2 = take.all.count, cut2 = max(0, cut - 800)
                    take.append(Self.room(0.5))
                    take.remove(cut2..<end2)
                    live.rewind(to: cut2, keeping: nil)
                    take.append(Self.room(0.3) + (try Self.speech("again.")) + Self.room(0.8))
                    Thread.sleep(forTimeInterval: 1.2)
                    second = cut2
                }
                let finished = DispatchSemaphore(value: 0)
                var text = ""
                live.finish(take.all) { result in
                    text = (try? result.get()) ?? "error"
                    finished.signal()
                }
                finished.wait()
                transcriber.release()
                // What the kept audio alone says.
                let keptAlone = (try? session.run(Array(pcm[..<cut]), options: RunOptions()).text) ?? "?"
                let after = take.all
                let newAlone = (try? session.run(Array(after[min(cut, after.count)...]), options: RunOptions()).text) ?? "?"
                let key = target.text.lowercased().filter(\.isLetter)
                let count = text.lowercased().split(whereSeparator: { !$0.isLetter }).filter { $0 == Substring(key) }.count
                let expected = second != nil ? 0 : c.replacement.lowercased().split(whereSeparator: { !$0.isLetter }).filter { $0 == Substring(key) }.count
                // With the caption, the text is the words left dark and then the replacement, word for word.
                let keys = { (t: String) in t.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init) }
                let want = second.map { keys(Rewind.kept(Rewind.within(Array(caption.prefix(kept)), 0..<cut), line: $0).map(\.text).joined(separator: " ") + " again.") }
                    ?? keys(caption.prefix(kept).map(\.text).joined(separator: " ") + " " + c.replacement)
                // Without it the cut may keep or take a word either side, but what was said next is there.
                let rep = keys(c.replacement), got = keys(text)
                // No start of the word taken left before it ("edit editing").
                let fragment = got.contains { $0.count >= 3 && $0 != key && key.hasPrefix($0) && !rep.contains($0) }
                let exact = aim == .noCaption ? got.count > rep.count && Array(got.suffix(rep.count)) == rep && !fragment : got == want
                // The audio kept, heard alone, must not say the word taken or its start.
                let dark = keys(caption.prefix(kept).map(\.text).joined(separator: " "))
                let heardKept = keys(keptAlone)
                // More words than were left dark, or the start of the first grey word.
                let firstGrey = kept < caption.count ? keys(caption[kept].text).first ?? "" : ""
                let leak = aim != .noCaption && (heardKept.count > dark.count
                    || (heardKept.last.map { $0.count >= 2 && firstGrey.hasPrefix($0) && $0 != dark.last } ?? false))
                let dup = count > expected || !exact || text == "error" || leak
                if dup { dupes += 1 }
                let ms = { (s: Int) in Int(Double(s) / 16) }
                report.append("""
                    [\(count > expected ? "DUP" : !exact ? "OFF" : leak ? "LEAK" : "ok ")] \(c.said) | \(aim.rawValue)
                      target "\(target.text)" \(ms(lead + target.range.lowerBound))–\(ms(lead + target.range.upperBound)) ms; line \(ms(edit.line)) cut \(ms(cut)) (cut − start \(ms(cut - start)) ms)
                      caption kept: \(caption.prefix(kept).map(\.text).joined(separator: " ")) | grey: \(caption.dropFirst(kept).map(\.text).joined(separator: " "))
                      grey word est \(kept < caption.count ? "\(ms(caption[kept].start))–\(ms(caption[kept].end))" : "-") ms
                      kept audio alone: \(keptAlone)
                      after the cut alone: \(newAlone)
                      final: \(text)
                    """)
            }
        }
        let out = report.joined(separator: "\n")
        print(out)
        try out.write(toFile: ProcessInfo.processInfo.environment["HUM_REWIND_REPRO"]!, atomically: true, encoding: .utf8)
        #expect(dupes == 0)
    }
}
