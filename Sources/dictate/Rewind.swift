import Foundation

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

    /// How many decoded pieces, ending at `ends`, a cut at `cut` keeps: those
    /// over before it. A piece the cut lands in is decoded again from its start.
    static func kept(_ ends: [Int], cut: Int) -> Int {
        ends.prefix { $0 <= cut }.count
    }
}
