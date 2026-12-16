import AppKit

/// Taking back the end of a recording while it goes on: where a cut lands,
/// and what survives it. The line moves freely and greys the words it
/// passes; the cut goes to the gap before the first of them, so none of a
/// grey word is kept, and the text kept is the words left dark.
enum Rewind {
    /// A quiet run at least this long is a pause a cut may land in. Shorter
    /// gaps fall between words.
    static let minPauseSeconds = 0.25
    /// A cut sits this far into its pause (or halfway, if the pause is
    /// shorter), keeping the soft end of the last word.
    static let tailSeconds = 0.15

    /// Sample indices a cut may land on, in order: the start, a point in each
    /// pause, and the end (no cut). Quiet is by the whole take's room.
    static func stops(_ pcm: [Float], rate: Int) -> [Int] {
        let frame = max(1, Int(Silence.frameSeconds * Double(rate)))
        let levels = Silence.levels(pcm[...], frame: frame)
        let threshold = Silence.threshold(levels[...])
        let minRun = Int(minPauseSeconds / Silence.frameSeconds)
        let tail = Int(tailSeconds / Silence.frameSeconds)
        var stops = [0]
        var f = 0
        // A pause before any sound is the start; one still open at the end is the end.
        while f < levels.count && levels[f] <= threshold { f += 1 }
        while f < levels.count {
            guard levels[f] <= threshold else { f += 1; continue }
            var end = f
            while end < levels.count && levels[end] <= threshold { end += 1 }
            if end - f >= minRun && end < levels.count {
                stops.append((f + min(tail, (end - f) / 2)) * frame)
            }
            f = end
        }
        if pcm.count > 0 { stops.append(pcm.count) }
        return stops
    }

    /// A pause this close before the line takes the cut.
    static let snapSeconds = 0.25
    /// Otherwise the cut goes to the quietest frame this close before the line.
    static let nudgeSeconds = 0.1
    /// How far before the first word taken its cut may go looking for the
    /// gap: word places are estimates, often 0.1 to 0.15 s late.
    static let gapSeconds = 0.4

    /// Where a cut at `sample` lands, before the words are known: the nearest
    /// of `stops` within `snapSeconds` before it, else the middle of the
    /// quietest frame of `levels` (one per `frame` samples) within
    /// `nudgeSeconds` before it. Never after `sample`: a cut that settled
    /// later would keep the start of a word the line took.
    static func snap(_ sample: Int, stops: [Int], levels: [Float], frame: Int, rate: Int) -> Int {
        let reach = Int(snapSeconds * Double(rate))
        if let stop = stops.last(where: { $0 <= sample && sample - $0 <= reach }) { return stop }
        return quietest(levels, in: max(0, sample - Int(nudgeSeconds * Double(rate)))...sample, frame: frame) ?? sample
    }

    /// Where a cut with the line at `sample` lands once `words` are known,
    /// and how many words it keeps. The line greys each word whose middle is
    /// right of it, as `Caption.kept`; the cut goes to the gap before the
    /// first of them, never after its estimated start. Word places are
    /// estimates, often late, and no rule can tell for sure which quiet is
    /// the gap, so it errs toward taking more: it looks back as far as
    /// `gapSeconds`, into the word kept before if need be (not before its
    /// start), to the earliest run of quiet frames (under `threshold`), a
    /// little before the run's end; else to the quietest frame after the
    /// middle of the word kept before. The words kept are the text kept
    /// whatever the audio holds (`keep`), so a grey word's start left in the
    /// audio cannot come back. The cut is never past both the line and
    /// `gapSeconds` after the last word kept: audio between words shown, or
    /// before the first, may be speech whose caption failed. A grey word that starts
    /// with the word before it (one estimated at no length) cannot be cut
    /// apart from it, so it stays. With none grey the last word stays whole.
    /// It looks back from the line as well, which may sit in the real gap.
    static func cut(_ sample: Int, words: [Word], stops: [Int], levels: [Float], threshold: Float,
                    frame: Int, rate: Int) -> (at: Int, kept: Int) {
        let line = snap(sample, stops: stops, levels: levels, frame: frame, rate: rate)
        guard !words.isEmpty else { return (line, 0) }
        let mids = words.map { ($0.start + $0.end) / 2 }
        var k = mids.firstIndex { $0 >= sample } ?? words.count
        while k > 0 && k < words.count && words[k].start <= words[k - 1].start { k += 1 }
        guard k < words.count else { return (max(line, words[k - 1].end), k) }
        let hi = words[k].start
        // From before the line too: it may sit in the real gap, well before an estimate running late.
        let reach = max(0, min(hi - Int(gapSeconds * Double(rate)), sample - Int(gapLeadSeconds * Double(rate))))
        let floor = k > 0 ? words[k - 1].start + 1 : 0
        var at: Int
        if let gap = earliestQuiet(levels, in: max(floor, reach)...hi, threshold: threshold, frame: frame) {
            at = max(gap.lowerBound, gap.upperBound - min(Int(gapLeadSeconds * Double(rate)), gap.count / 2))
        } else {
            let lo = k > 0 ? min(hi, mids[k - 1] + 1) : 0
            at = max(lo, quietest(levels, in: max(lo, reach)...hi, frame: frame) ?? hi)
        }
        at = min(hi, at)
        let bound = k > 0 ? max(line, min(hi, words[k - 1].end + Int(gapSeconds * Double(rate)))) : line
        return (max(floor, min(at, bound)), k)
    }

    /// A cut in a gap sits this far before the next word, or halfway into a shorter gap.
    static let gapLeadSeconds = 0.1

    /// The samples of the earliest run of whole frames of `levels` at or
    /// under `threshold` inside `range`; nil if none.
    static func earliestQuiet(_ levels: [Float], in range: ClosedRange<Int>, threshold: Float, frame: Int) -> Range<Int>? {
        let first = (range.lowerBound + frame - 1) / frame, last = min(levels.count, (range.upperBound + 1) / frame) - 1
        guard first <= last, let start = (first...last).first(where: { levels[$0] <= threshold }) else { return nil }
        var end = start
        while end <= last && levels[end] <= threshold { end += 1 }
        return (start * frame)..<(end * frame)
    }

    /// The middle of the quietest whole frame of `levels` (one per `frame`
    /// samples) inside `range`, the latest of equals; nil if none fits.
    static func quietest(_ levels: [Float], in range: ClosedRange<Int>, frame: Int) -> Int? {
        let first = (range.lowerBound + frame - 1) / frame, last = min(levels.count, (range.upperBound + 1) / frame) - 1
        guard first <= last else { return nil }
        var best = first
        for f in first...last where levels[f] <= levels[best] { best = f }
        return best * frame + frame / 2
    }

    /// The stop nearest `sample`.
    static func nearest(_ stops: [Int], to sample: Int) -> Int {
        stops.min { abs($0 - sample) < abs($1 - sample) } ?? 0
    }

    struct Word: Equatable {
        let text: String
        /// Where it is estimated to start and end in the take, in samples.
        let start: Int, end: Int
    }

    /// The row of words under a rewind, laid out once so it holds still while
    /// the line moves: only which words are grey changes. It ends under the
    /// end of the take, and slides only when the cut goes back past what fits.
    struct Caption: Equatable {
        /// Where each word starts, from the row's own left end.
        let starts: [CGFloat]
        let widths: [CGFloat]
        /// The middle of each word in the take, in samples.
        let mids: [Int]
        /// Samples in the take.
        let end: Int
        var width: CGFloat { (starts.last ?? 0) + (widths.last ?? 0) }

        init(_ words: [Word], widths: [CGFloat], space: CGFloat, end: Int) {
            var x: CGFloat = 0
            starts = widths.map { w in defer { x += w + space }; return x }
            self.widths = widths
            mids = words.map { ($0.start + $0.end) / 2 }
            self.end = end
        }

        /// How many words a line at sample `line` keeps: a word is kept when
        /// most of it is left of the line.
        func kept(line: Int) -> Int { mids.firstIndex { $0 >= line } ?? mids.count }

        /// Where in the row a line at sample `line` falls: on a word's middle
        /// when it is at that word's middle in the take, and evenly between.
        /// Unlike `kept` it has no steps, so a row that follows it glides.
        func place(line: Int) -> CGFloat {
            guard !mids.isEmpty else { return 0 }
            // The take's start and end, then each word's middle, as (sample, x).
            let i = kept(line: line)
            let before = i == 0 ? (0, CGFloat(0)) : (mids[i - 1], starts[i - 1] + widths[i - 1] / 2)
            let after = i == mids.count ? (max(end, before.0), width) : (mids[i], starts[i] + widths[i] / 2)
            guard after.0 > before.0 else { return after.1 }
            let t = CGFloat(min(max(line, before.0), after.0) - before.0) / CGFloat(after.0 - before.0)
            return before.1 + (after.1 - before.1) * t
        }

        /// The row's left end in a view showing it from `left` to `right`,
        /// for a line at sample `line`. A row that fits never moves: it ends
        /// at `right`. A longer one also ends there until the line's place
        /// comes within `lead` of `left`; then it slides right to keep that
        /// much of the kept words in view, stopping once its start shows.
        func origin(line: Int, left: CGFloat, right: CGFloat, lead: CGFloat) -> CGFloat {
            let rest = right - width
            return min(max(rest, left), max(rest, left + lead - place(line: line)))
        }
    }

    /// Each word of `spans` (a piece's place in `pcm` and its text) with an
    /// estimated place: the model gives no timings, so a piece's words are
    /// laid along its speech in order, each taking time by its length, and
    /// the pauses between are skipped.
    static func place(_ spans: [(range: Range<Int>, text: String)], in pcm: [Float], rate: Int) -> [Word] {
        let frame = max(1, Int(Silence.frameSeconds * Double(rate)))
        var out: [Word] = []
        for (range, text) in spans {
            let range = range.clamped(to: 0..<pcm.count)
            let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard !words.isEmpty, !range.isEmpty else { continue }
            let levels = Silence.levels(pcm[range], frame: frame)
            let threshold = Silence.threshold(levels[...])
            var speech = levels.indices.filter { levels[$0] > threshold }
            if speech.isEmpty { speech = Array(levels.indices) }
            if speech.isEmpty { speech = [0] }
            // A frame of speech per share of the letters, a letter's worth for the space.
            let weights = words.map { Double($0.count + 1) }
            let total = weights.reduce(0, +)
            var done = 0.0
            for (word, weight) in zip(words, weights) {
                let a = Int(done / total * Double(speech.count))
                done += weight
                let b = max(a, Int(done / total * Double(speech.count)) - 1)
                out.append(Word(text: word, start: range.lowerBound + speech[min(a, speech.count - 1)] * frame,
                                end: range.lowerBound + (speech[min(b, speech.count - 1)] + 1) * frame))
            }
        }
        return out
    }

    /// Whether a line moving from `from` to `to` (fractions of the take) went
    /// over one of `marks`, or landed on one, either way.
    static func passed(_ marks: [CGFloat], from: CGFloat, to: CGFloat) -> Bool {
        guard from != to else { return false }
        return marks.contains { to < from ? $0 < from && $0 >= to : $0 > from && $0 <= to }
    }

    /// Whether closing a rewind knocks to say recording has taken over again:
    /// only when the fingers let it go (`resuming`), and only while that same
    /// take is still shown and recording with no new rewind open. A close
    /// because the take stopped, was cancelled or hid does not knock.
    static func knocksOnResume(resuming: Bool, shown: Bool, recording: Bool, sameTake: Bool, rewinding: Bool) -> Bool {
        resuming && shown && recording && sameTake && !rewinding
    }

    /// What the trackpad does at each moment of a rewind. Opening, and
    /// recording taking over again once it closes, knock twice, firmly, so they
    /// read apart from the light tick of passing a sentence end while scrubbing.
    enum Feel {
        case open, sentence, resume

        /// Each tap: its pattern and its delay after the first, in seconds.
        var taps: [(pattern: NSHapticFeedbackManager.FeedbackPattern, after: Double)] {
            switch self {
            case .open, .resume: [(.levelChange, 0), (.generic, 0.07)]
            case .sentence: [(.alignment, 0)]
            }
        }

        func play() {
            for tap in taps {
                if tap.after == 0 { NSHapticFeedbackManager.defaultPerformer.perform(tap.pattern, performanceTime: .now); continue }
                DispatchQueue.main.asyncAfter(deadline: .now() + tap.after) {
                    NSHapticFeedbackManager.defaultPerformer.perform(tap.pattern, performanceTime: .now)
                }
            }
        }
    }

    /// What a rewind keeps of the decoded pieces ending at `ends`: how many,
    /// and what is left between the last of them and the cut, as pieces each
    /// with its end and its text; nil to decode it again. With `kept`, the
    /// words left dark of a caption that took the pieces up to `captionFrom`
    /// as they were and decoded the rest itself in pieces ending at
    /// `captionEnds`, pieces decoded since are dropped too: their cuts can
    /// differ from the caption's, so their text could hold a word shown grey
    /// or repeat one kept. The caption's pieces and words stand for all of
    /// it, cut short at the cut.
    static func keep(_ ends: [Int], cut: Int, captionFrom: Int?, captionEnds: [Int] = [], kept: [Word]?)
        -> (pieces: Int, left: [(end: Int, words: [Word])]?) {
        // Without words to keep, pieces decoded since the caption go too: one may hold a word it showed grey.
        guard let kept, let captionFrom else { return (Rewind.kept(ends, cut: min(cut, captionFrom ?? cut)), nil) }
        let n = Rewind.kept(ends, cut: min(cut, captionFrom))
        var start = n > 0 ? ends[n - 1] : 0
        guard cut > start else { return (n, []) }
        var left: [(end: Int, words: [Word])] = []
        for end in captionEnds.filter({ $0 > start && $0 < cut }).sorted() + [cut] {
            // Every word of `kept` is kept: one placed past the cut still belongs to the last piece.
            let words = kept.filter { $0.start >= start && ($0.start < end || end == cut) }
            left.append((end, words))
            start = end
        }
        return (n, left)
    }

    /// `words`, each kept, squeezed into `range` where it reaches past it: a
    /// cut may fall before a kept word's estimated middle, and a later rewind
    /// that judges by middles must still see it as before that cut.
    static func within(_ words: [Word], _ range: Range<Int>) -> [Word] {
        guard !range.isEmpty else { return words }
        return words.map { w in
            let start = min(max(w.start, range.lowerBound), range.upperBound - 1)
            return Word(text: w.text, start: start, end: max(start + 1, min(w.end, range.upperBound)))
        }
    }

    /// The words of `words` a line at `line` leaves dark, as `Caption.kept`:
    /// those whose middle is left of it.
    static func kept(_ words: [Word], line: Int) -> [Word] {
        words.filter { ($0.start + $0.end) / 2 < line }
    }

    /// Which of the pieces kept by a cut at `cut` have their seam probed
    /// again: those whose probe read past the cut (`probeEnds`: how far each
    /// probe read, nil if not probed yet). A probe that stopped short of the
    /// cut stands. (The last piece, which meets what is said next, always is.)
    static func reprobed(_ probeEnds: [Int?], cut: Int) -> [Int] {
        probeEnds.indices.filter { (probeEnds[$0] ?? 0) > cut }
    }

    /// How many decoded pieces, ending at `ends`, a cut at `cut` keeps: those
    /// over before it. A piece the cut lands in is decoded again from its start.
    static func kept(_ ends: [Int], cut: Int) -> Int {
        ends.prefix { $0 <= cut }.count
    }

    /// What VoiceOver says as a rewind opens.
    static func announcement(opened: Bool) -> String { "Rewind" }

    /// What VoiceOver says as a rewind closes: how much it cut, or that it cut nothing.
    static func announcement(cut: Int, end: Int, rate: Int) -> String {
        guard cut < end, rate > 0 else { return "Rewind closed" }
        return String(format: "Cut %.1f seconds", Double(end - cut) / Double(rate))
    }
}
