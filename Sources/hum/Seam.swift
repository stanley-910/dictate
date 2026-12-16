import Foundation

/// The join between two pieces decoded apart. The model ends every clip with
/// a full stop and starts the next with a capital, so a cut in a pause
/// mid-sentence reads as a new sentence. A probe, a short decode that heard
/// both sides of the cut, says whether the sentence runs on.
enum Seam {
    /// Words at each side of the cut matched against the probe.
    static let anchorWords = 3
    /// Words the probe may hear at the cut that neither piece kept: a clip
    /// often drops a trailing "and" or "so".
    static let maxDropped = 2

    /// `left` and `right` with the full stop between them taken out when
    /// `probe` runs through the cut without ending a sentence: the stop
    /// becomes the probe's comma (if any), words the probe heard at the cut
    /// go back in, and `right`'s first word is lowercased unless it is "I"
    /// or the probe capitalizes it too. Unchanged when the probe ends a
    /// sentence there, or cannot be lined up with both sides for sure.
    /// A left piece that ends with no stop (a comma, or nothing) gets the
    /// same: its lost words back and `right`'s capital taken down.
    /// `rewound`: `left` is what a rewind kept, the words left dark. Words the
    /// probe heard at the cut are skipped, never put back: they are the start
    /// of a word taken back. And since those words carry no stop of their
    /// own, one the probe hears at the cut is added, in place of a comma.
    static func mend(_ left: String, _ right: String, probe: String, rewound: Bool = false) -> (String, String) {
        let restoring = !rewound
        let l = words(left), r = words(right), p = words(probe)
        guard let lastLeft = l.last, let firstRight = r.first else { return (left, right) }
        let stop = lastLeft.text.hasSuffix(".") && !lastLeft.text.hasSuffix("...")
        // Without a stop, only a comma or the like may end it: a question stays one.
        let own = trailing(lastLeft.text)
        guard stop || own.allSatisfy({ ",;:".contains($0) }),
              let (at, dropped) = align(l, r, in: p) else { return (left, right) }
        // `at` is the probe's copy of left's last word; the cut follows it or the dropped words.
        // A rewind's dropped words are the start of a word taken back: never its stop.
        let through = p[at...(at + (rewound ? 0 : dropped))]
        if let end = through.first(where: { endsSentence($0.text) }) {
            // The sentence ends here; a rewind's words get the probe's stop.
            let mark = trailing(end.text).filter { ".?!…".contains($0) }
            return rewound && !stop ? (String(left.dropLast(own.count)) + mark, right) : (left, right)
        }

        // The comma heard after the last word kept: a dropped word's, once it is back.
        let carried = trailing(p[at + (restoring ? dropped : 0)].text).filter { ",;:".contains($0) }
        var head = String(left.dropLast(stop ? 1 : own.count))
        if dropped > 0 && restoring {
            head += " " + p[(at + 1)...(at + dropped)].map { stripped($0.text) }.joined(separator: " ")
        }
        // The piece's own comma stays unless the probe put the words after it.
        head += stop || (dropped > 0 && restoring && !carried.isEmpty) ? carried : own.isEmpty ? carried : own

        var tail = right
        // After a taken word's stop, the probe's capital says nothing about this seam.
        let heard = rewound && dropped > 0 && p[(at + 1)...(at + dropped)].contains { endsSentence($0.text) } ? "" : p[at + dropped + 1].text
        if !keepsCapital(firstRight, probe: heard),
           let i = right.firstIndex(where: \.isLetter), right[i].isUppercase,
           right.distance(from: right.startIndex, to: i) < firstRight.text.count {
            tail.replaceSubrange(i...i, with: right[i].lowercased())
        }
        return (head, tail)
    }

    /// `left`, the words a rewind kept with nothing said after them, ending
    /// its sentence as `probe` (a decode across its end) heard it: a comma
    /// or nothing at its end becomes the probe's stop after its last word.
    /// Unchanged when it already ends a sentence, or the probe has no stop
    /// there.
    static func close(_ left: String, probe: String) -> String {
        let l = words(left), p = words(probe)
        // The probe's place for the last word: the words before it there match too.
        let context = min(3, l.count)
        guard let last = l.last, !endsSentence(last.text),
              let at = p.indices.last(where: { at in
                  at + 1 >= context && (1...context).allSatisfy { p[at + 1 - $0].key == l[l.count - $0].key }
              }), endsSentence(p[at].text) else { return left }
        let own = trailing(last.text)
        guard own.allSatisfy({ ",;:".contains($0) }) else { return left }
        return String(left.dropLast(own.count)) + trailing(p[at].text).filter { ".?!…".contains($0) }
    }

    /// Where `left`'s last words and `right`'s first words sit in `probe`,
    /// with up to `maxDropped` probe words between: the index of left's last
    /// word and the number of words between. nil when no place matches
    /// enough of both, or two places match equally well.
    static func align(_ left: [Word], _ right: [Word], in probe: [Word]) -> (at: Int, dropped: Int)? {
        let l = left.suffix(anchorWords).map(\.key), r = right.prefix(anchorWords).map(\.key)
        guard !l.isEmpty, !r.isEmpty else { return nil }
        // The words touching the cut must match, and one more on each side if there is one.
        let needLeft = min(2, l.count), needRight = min(2, r.count)
        var best: (at: Int, dropped: Int, score: Int)?
        var tied = false
        for at in probe.indices {
            for dropped in 0...maxDropped {
                let start = at + dropped + 1
                guard start < probe.count else { break }
                let leftHits = l.reversed().enumerated().filter { k, key in at - k >= 0 && probe[at - k].key == key }
                let rightHits = r.enumerated().filter { k, key in start + k < probe.count && probe[start + k].key == key }
                guard leftHits.first?.offset == 0, rightHits.first?.offset == 0,
                      leftHits.count >= needLeft, rightHits.count >= needRight else { continue }
                let left = leftHits.count, right = rightHits.count
                // A dropped word costs a match, so the closer reading wins.
                let score = left + right - dropped
                if let b = best, b.score == score { tied = true }
                if best == nil || score > best!.score { best = (at, dropped, score); tied = false }
            }
        }
        guard let best, !tied else { return nil }
        return (best.at, best.dropped)
    }

    /// Joins `left`, a piece's text, to `combined`, a decode that heard the
    /// end of that piece and everything after it in one pass. The two are
    /// lined up on left's last words; past them, `combined` is what the
    /// model heard in context, so it keeps a word left lost at the cut and
    /// decides the sentence break and capital there. Left keeps its text but
    /// takes combined's punctuation on its last word. Returns the new left
    /// and the rest; nil when the two cannot be lined up for sure.
    static func splice(_ left: String, _ combined: String) -> (left: String, rest: String)? {
        let lt = tokens(left), ct = tokens(combined)
        let lw = lt.indices.filter { !lt[$0].key.isEmpty }, cw = ct.indices.filter { !ct[$0].key.isEmpty }
        guard !lw.isEmpty else { return nil }
        // Exactly first; then allowing a letter off in a longer word and a
        // last word only the piece heard (often half a word at the cut).
        for loose in [false, true] {
            var best: (at: Int, skip: Int, hits: Int)?
            var tied = false
            for skip in 0...(loose ? 1 : 0) where lw.count - skip >= 1 {
                let need = min(2, lw.count - skip)
                for (n, at) in cw.enumerated() {
                    var hits = 0
                    while hits < min(anchorWords, lw.count - skip), n - hits >= 0,
                          same(ct[cw[n - hits]].key, lt[lw[lw.count - 1 - skip - hits]].key, loose: loose) { hits += 1 }
                    guard hits >= need else { continue }
                    // A skipped word costs a match, so the closer reading wins.
                    let score = hits - skip
                    if let b = best, b.hits - b.skip == score { tied = true }
                    if best == nil || score > best!.hits - best!.skip { best = (at, skip, hits); tied = false }
                }
            }
            guard let best else { continue }
            if tied { return nil }
            let last = lw[lw.count - 1 - best.skip]
            var head = lt[..<last].map(\.text)
            // A word heard a little differently is taken as the context heard it.
            head.append(lt[last].key == ct[best.at].key ? stripped(lt[last].text) + trailing(ct[best.at].text) : ct[best.at].text)
            return (head.joined(separator: " "), ct[(best.at + 1)...].map(\.text).joined(separator: " "))
        }
        return nil
    }

    /// Whether two word keys are the same word; `loose`, also one letter
    /// off in a word of four or more.
    static func same(_ a: String, _ b: String, loose: Bool) -> Bool {
        if a == b { return true }
        guard loose, min(a.count, b.count) >= 4, abs(a.count - b.count) <= 1 else { return false }
        let x = Array(a), y = Array(b)
        var i = 0, j = 0, edits = 0
        while i < x.count && j < y.count {
            if x[i] == y[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if x.count > y.count { i += 1 } else if y.count > x.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (x.count - i) + (y.count - j) <= 1
    }

    /// Every whitespace-separated token, with its key (empty for bare punctuation).
    private static func tokens(_ text: String) -> [Word] {
        text.split(whereSeparator: \.isWhitespace).map { token in
            Word(text: String(token), key: token.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" })
        }
    }

    struct Word: Equatable {
        let text: String
        /// Lowercase letters, digits and apostrophes: how words are compared.
        let key: String
    }

    /// Whitespace-separated words; bare punctuation ("-", "—") is left out.
    static func words(_ text: String) -> [Word] {
        text.split(whereSeparator: \.isWhitespace).compactMap { token in
            let key = token.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" }
            return key.isEmpty ? nil : Word(text: String(token), key: key)
        }
    }

    private static func endsSentence(_ word: String) -> Bool {
        trailing(word).contains { ".?!…".contains($0) }
    }

    /// The punctuation a word ends with.
    private static func trailing(_ word: String) -> String {
        String(word.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
    }

    private static func stripped(_ word: String) -> String {
        String(word.dropLast(trailing(word).count))
    }

    /// "I" and its contractions, acronyms, and words the probe also writes
    /// with a capital mid-sentence (names) keep theirs.
    private static func keepsCapital(_ word: Word, probe: String) -> Bool {
        if word.key == "i" || word.key.hasPrefix("i'") || word.key.hasPrefix("i’") { return true }
        let letters = word.text.filter(\.isLetter)
        if letters.count > 1 && letters.allSatisfy(\.isUppercase) { return true }
        return probe.first(where: \.isLetter)?.isUppercase ?? false
    }
}
