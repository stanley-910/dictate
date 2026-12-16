import AppKit

/// Taking back the end of a recording while it goes on: where a cut lands,
/// and what survives it. The line moves freely; the cut is pulled into a
/// pause close by, or the quietest moment right at the line, so it rarely
/// slices a word.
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

    /// A pause this close to the line takes the cut.
    static let snapSeconds = 0.25
    /// Otherwise the cut goes to the quietest frame this close to the line.
    static let nudgeSeconds = 0.1

    /// Where a cut at `sample` lands: the nearest of `stops` within
    /// `snapSeconds`, else the middle of the quietest frame of `levels` (one
    /// per `frame` samples) within `nudgeSeconds`.
    static func snap(_ sample: Int, stops: [Int], levels: [Float], frame: Int, rate: Int) -> Int {
        let stop = nearest(stops, to: sample)
        if abs(stop - sample) <= Int(snapSeconds * Double(rate)) { return stop }
        let reach = max(0, Int(nudgeSeconds * Double(rate)) / frame)
        let at = sample / frame
        let frames = levels.indices.filter { abs($0 - at) <= reach }
        guard let quiet = frames.min(by: { levels[$0] < levels[$1] }) else { return sample }
        return quiet * frame + frame / 2
    }

    /// The stop nearest `sample`.
    static func nearest(_ stops: [Int], to sample: Int) -> Int {
        stops.min { abs($0 - sample) < abs($1 - sample) } ?? 0
    }

    struct Word: Equatable {
        let text: String
        /// Where it starts and ends in the take, in samples.
        let start: Int, end: Int
        /// Heard there by the model (`Transcriber.decodeTimed`); otherwise estimated (`place`).
        var timed = false
    }

    /// A decoded piece: where it sits in the take, its text, and its words'
    /// places when the model timed them.
    struct Span: Equatable {
        let range: Range<Int>
        let text: String
        var words: [Word]? = nil
    }

    /// Where a cut that snapped to `snapped` lands once kept to the words: in
    /// the space between the last word the line keeps (`kept`, by their
    /// middles) and the first it takes, so it never slices a word and takes
    /// exactly the words shown grey. Only timed words are trusted for this;
    /// estimated ones leave the cut where it snapped.
    static func between(_ words: [Word], line: Int, snapped: Int, end: Int) -> Int {
        guard !words.isEmpty, words.allSatisfy(\.timed) else { return snapped }
        let kept = words.firstIndex { ($0.start + $0.end) / 2 >= line } ?? words.count
        let lo = kept > 0 ? words[kept - 1].end : 0
        let hi = kept < words.count ? words[kept].start : end
        return hi <= lo ? lo : min(max(snapped, lo), hi)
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
        place(spans.map { Span(range: $0.range, text: $0.text) }, in: pcm, rate: rate)
    }

    /// `place`, using the model's own timings for a piece that has them.
    static func place(_ spans: [Span], in pcm: [Float], rate: Int) -> [Word] {
        let frame = max(1, Int(Silence.frameSeconds * Double(rate)))
        var out: [Word] = []
        for span in spans {
            if let timed = span.words, !timed.isEmpty { out += timed; continue }
            let (spanRange, text) = (span.range, span.text)
            let range = spanRange.clamped(to: 0..<pcm.count)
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

    /// Words timed in squeezed audio (`decodeTimed`), placed in the recording:
    /// back past the pauses `gaps` took out of a piece starting `at` there.
    static func timed(_ words: [(text: String, range: Range<Int>)], gaps: [Range<Int>], at start: Int) -> [Rewind.Word] {
        words.map { w in
            let a = Silence.unsqueeze(w.range.lowerBound, gaps: gaps)
            let b = max(a, Silence.unsqueeze(max(w.range.lowerBound, w.range.upperBound - 1), gaps: gaps) + 1)
            return Rewind.Word(text: w.text, start: start + a, end: start + b, timed: true)
        }
    }

    /// What the trackpad does at each moment of a rewind. Opening and letting
    /// go knock twice, firmly, so they read apart from the light tick of
    /// catching on a sentence end while scrubbing. Letting go is the last moment
    /// a tap can be felt: the cut, and talking again, follow once the fingers are off.
    enum Feel {
        case open, sentence, release

        /// Each tap: its pattern and its delay after the first, in seconds.
        var taps: [(pattern: NSHapticFeedbackManager.FeedbackPattern, after: Double)] {
            switch self {
            case .open, .release: [(.levelChange, 0), (.generic, 0.07)]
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

    /// How many decoded pieces, ending at `ends`, a cut at `cut` keeps: those
    /// over before it. A piece the cut lands in is decoded again from its start.
    static func kept(_ ends: [Int], cut: Int) -> Int {
        ends.prefix { $0 <= cut }.count
    }
}
