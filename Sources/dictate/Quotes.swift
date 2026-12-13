import Foundation

/// Spoken quote marks: "quote blank slate unquote" -> `"blank slate"`. The
/// model writes the words, not the marks.
///
/// - Paired: "quote ... unquote" (or "end quote", "close quote", "end of
///   quote") quotes what is between.
/// - "quote unquote X" quotes X: to the end of the sentence when it opens
///   one, else to the next punctuation mark.
/// - A lone "quote" counts only when the model set it off as a command: at
///   the start of a sentence with a comma or a capital after it ("Quote When
///   I want ..."), or with commas on both sides mid-sentence ("like, quote,
///   dog."). It runs to the same end as "quote unquote". Otherwise a lone
///   "quote" is the noun or the verb ("Locke's quote blank slate idea").
///
/// The model's pause commas around a quote mid-sentence go:
/// "recognizing, quote, nurse, unquote, faster" -> `recognizing "nurse" faster`.
enum Quotes {
    /// The most words a quote may hold; a longer stretch is more likely a
    /// "quote" and an "unquote" that do not belong together.
    static let maxWords = 40

    /// A "quote" after these is the noun: "a quote from them", "the end of the quote".
    static let nouns: Set<String> = ["a", "an", "the", "this", "that", "my", "your", "his", "her", "our", "their",
                                     "end", "close", "favorite", "famous"]
    /// After these the comma before a quote is the sentence's own: "She said, quote, ...".
    static let speech: Set<String> = ["said", "says", "say", "asked", "asks", "ask", "wrote", "writes", "write",
                                      "replied", "replies", "answered", "answers", "told", "tells", "goes", "went",
                                      "thought", "thinks", "judge", "judged", "judges", "yelled", "shouted"]

    static func apply(_ text: String) -> String {
        var text = text.replacingOccurrences(of: #"(?i)\bquote-unquote\b"#, with: "quote unquote", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)\b(open|close|end)-(quotes?)\b"#, with: "$1 $2", options: .regularExpression)
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let bare = { (w: String) in w.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        func at(_ k: Int) -> String? { k >= 0 && k < words.count ? bare(words[k]) : nil }
        let endsWord = { (w: String) in w.last?.isLetter == true || w.last?.isNumber == true }

        /// The length of a close word at `j`: "unquote", "end quote", "end of the quote".
        func close(_ j: Int) -> Int? {
            if at(j) == "unquote", !(at(j - 1) == "quote" && endsWord(words[j - 1])) { return 1 }
            guard endsWord(words[j]) || j + 1 >= words.count else { return nil }
            if at(j) == "end" || at(j) == "close", let q = at(j + 1), q == "quote" || q == "quotes" { return 2 }
            if at(j) == "end", at(j + 1) == "of", endsWord(words[j + 1]) {
                if at(j + 2) == "quote" { return 3 }
                if at(j + 2) == "the", endsWord(words[j + 2]), at(j + 3) == "quote" { return 4 }
            }
            return nil
        }
        /// The length of an opening "quote" or "open quote" at `i`.
        func start(_ i: Int) -> Int? {
            if at(i) == "open", endsWord(words[i]), at(i + 1) == "quote" { return 2 }
            guard at(i) == "quote" else { return nil }
            // "his quote unquote friends" is the idiom whatever comes before.
            if i > 0, endsWord(words[i - 1]), !(at(i + 1) == "unquote" && endsWord(words[i])) {
                if let b = at(i - 1), nouns.contains(b) || b == "open" { return nil }
                if at(i - 1) == "of", at(i - 2) == "end" || at(i - 2) == "the" { return nil }
            }
            return 1
        }
        /// Whether `i` opens a sentence.
        func opensSentence(_ i: Int) -> Bool {
            i == 0 || words[i - 1].last.map { ".?!".contains($0) } == true
        }

        var out: [String] = []
        var i = 0
        scan: while i < words.count {
            guard let length = start(i) else {
                out.append(words[i])
                i += 1
                continue
            }
            let mark = words[i + length - 1]
            var c = i + length
            let idiom = at(c) == "unquote"
            if idiom { c += 1 }
            guard c < words.count else { out.append(contentsOf: words[i..<words.count]); break }
            let sentence = opensSentence(i)
            let paused = i > 0 && words[i - 1].hasSuffix(",")

            var inner: [String] = []
            var trail = ""
            var next = 0
            if !idiom, let (j, n) = (c..<min(words.count, c + maxWords + 1)).lazy
                .prefix(while: { $0 == c || start($0) == nil })
                .compactMap({ j in close(j).map { (j, $0) } }).first, j > c {
                // Paired.
                inner = Array(words[c..<j])
                trail = String(words[j + n - 1].drop { $0.isLetter })
                next = j + n
            } else {
                // Unclosed: only where the model set it off as a command.
                let commaAfter = mark.hasSuffix(",") || mark.hasSuffix(":")
                let capitalAfter = words[c].first?.isUppercase == true
                guard idiom || (sentence && (commaAfter || capitalAfter)) || (paused && commaAfter) else {
                    out.append(words[i])
                    i += 1
                    continue
                }
                var j = c
                var cut = false
                while j < words.count {
                    if j > c, start(j) != nil { cut = true; break }
                    let w = words[j]
                    inner.append(w)
                    j += 1
                    if let p = w.last, sentence ? ".?!".contains(p) : ",.;:?!".contains(p) { break }
                }
                // Cut short by the next quote: "quote, dog or quote unquote, fruit".
                if cut, let last = inner.last.map(bare), last == "or" || last == "and", inner.count > 1 {
                    inner.removeLast()
                    j -= 1
                }
                guard inner.count <= maxWords else { out.append(words[i]); i += 1; continue }
                if let last = inner.last, let p = last.last, !p.isLetter, !p.isNumber, !(sentence && ".?!".contains(p)) {
                    trail = String(last.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
                    inner[inner.count - 1] = String(last.dropLast(trail.count))
                }
                next = j
            }
            var body = inner.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            while let last = body.last, ",;:".contains(last) { body.removeLast() }
            guard !body.isEmpty else { out.append(contentsOf: words[i..<next]); i = next; continue }
            // "quote I'm done. Unquote." keeps one full stop, inside.
            if trail == ".", let last = body.last, ".?!".contains(last) { trail = "" }
            // The model's pause commas either side.
            if paused {
                let before = bare(words[i - 1])
                if !speech.contains(before), !opensSentence(i - 1) { out[out.count - 1].removeLast() }
                if trail.hasPrefix(",") { trail.removeFirst() }
            }
            out.append("\"\(body)\"\(trail)")
            i = next
        }
        return out.joined(separator: " ")
    }
}
