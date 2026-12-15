import Foundation
import NaturalLanguage

/// Spoken quote marks: "quote blank slate unquote" -> `"blank slate"`. The
/// model writes the words, not the marks.
///
/// - Paired: "quote ... unquote" (or "end quote", "close quote", "end of
///   quote") quotes what is between.
/// - "quote unquote X" quotes X: to the end of the sentence when it opens
///   one, else to the next punctuation mark.
/// - Mid-sentence, "quote unquote X", "scare quotes X" and ", in quotes, X"
///   quote X's noun phrase: `his "friends" arrived late`.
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
    /// Before "scare quotes", words that make it the noun: "use scare quotes".
    static let prose: Set<String> = nouns.union(["use", "uses", "used", "in", "with", "put", "add", "without", "like"])

    /// How many of the `n` words from `c` make one noun phrase: "gut
    /// reaction" is two, "friends arrived late" one, "experts at every
    /// meeting" one, "are overused" none. Tagged in the whole sentence:
    /// alone, "safe" reads as a verb.
    static func phrase(_ words: Words, _ c: Int, _ n: Int) -> Int {
        let text = words.text(0, words.count)
        var starts: [String.Index] = []
        var at = text.startIndex
        for k in words.indices {
            starts.append(at)
            at = text.index(at, offsetBy: words[k].text.count)
            if at < text.endIndex { at = text.index(after: at) }
        }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        let nominal: Set<NLTag> = [.noun, .adjective, .number, .otherWord]
        for k in 0..<n {
            let w = words[c + k]
            guard !w.core.isEmpty else { return k }
            let (tag, _) = tagger.tag(at: text.index(starts[c + k], offsetBy: w.lead.count), unit: .word, scheme: .lexicalClass)
            if let tag, !nominal.contains(tag) { return k }
        }
        return n
    }

    /// Whether the second word of `text` is a person's name: "Quote
    /// Shakespeare directly". The tagger needs the word before to tell.
    static func name(_ text: String) -> Bool {
        guard let space = text.firstIndex(of: " ") else { return false }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        let (tag, _) = tagger.tag(at: text.index(after: space), unit: .word, scheme: .nameType)
        return tag == .personalName
    }

    static func apply(_ text: String) -> String {
        var text = text.replacingOccurrences(of: #"(?i)\bquote-unquote\b"#, with: "quote unquote", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)\b(open|close|end)-(quotes?)\b"#, with: "$1 $2", options: .regularExpression)
        let words = Words(text)
        func at(_ k: Int) -> String? { words.bare(k) }

        /// The length of a close word at `j`: "unquote", "end quote", "end of the quote".
        func close(_ j: Int) -> Int? {
            if at(j) == "unquote", !(at(j - 1) == "quote" && words[j - 1].endsWord) { return 1 }
            guard words[j].endsWord || j + 1 >= words.count else { return nil }
            if let n = Delimiters.closer(words, j, .quote) { return n }
            if at(j) == "end", at(j + 1) == "of", words[j + 1].endsWord {
                if at(j + 2) == "quote" { return 3 }
                if at(j + 2) == "the", words[j + 2].endsWord, at(j + 3) == "quote" { return 4 }
            }
            return nil
        }
        /// The length of an opening "quote" or "open quote" at `i`.
        func start(_ i: Int) -> Int? {
            if let (kind, n) = Delimiters.opener(words, i), kind == .quote { return n }
            // "scare quotes progress", "call it, in quotes, progress": a prefix
            // for the words after; "use scare quotes" and "put it in quotes" are prose.
            if at(i) == "scare", words[i].endsWord, at(i + 1) == "quotes",
               !(i > 0 && words[i - 1].endsWord && prose.contains(at(i - 1)!)) { return 2 }
            if at(i) == "in", i > 0, words[i - 1].paused, at(i + 1) == "quotes", words[i + 1].paused { return 2 }
            guard at(i) == "quote" else { return nil }
            // "his quote unquote friends" is the idiom whatever comes before.
            if i > 0, words[i - 1].endsWord, !(at(i + 1) == "unquote" && words[i].endsWord) {
                if let b = at(i - 1), nouns.contains(b) || b == "open" { return nil }
                if at(i - 1) == "of", at(i - 2) == "end" || at(i - 2) == "the" { return nil }
            }
            return 1
        }
        /// Whether `i` opens a sentence.
        let opensSentence = words.opensSentence

        var out: [String] = []
        var i = 0
        scan: while i < words.count {
            guard let length = start(i) else {
                out.append(words[i].text)
                i += 1
                continue
            }
            let mark = words[i + length - 1].text
            var c = i + length
            let prefix = at(i) == "scare" || at(i) == "in"
            let idiom = at(c) == "unquote" || prefix
            if at(c) == "unquote" { c += 1 }
            guard c < words.count else { out.append(words.text(i, words.count)); break }
            let sentence = opensSentence(i)
            let paused = i > 0 && words[i - 1].paused

            var inner: [String] = []
            var trail = ""
            var next = 0
            if !idiom, let (j, n) = (c..<min(words.count, c + maxWords + 1)).lazy
                .prefix(while: { $0 == c || start($0) == nil })
                .compactMap({ j in close(j).map { (j, $0) } }).first, j > c,
               !(j == c + 1 && Delimiters.notInside.contains(words[c].bare)) {
                // Paired.
                inner = words.items[c..<j].map(\.text)
                trail = String(words[j + n - 1].text.drop { $0.isLetter })
                next = j + n
            } else {
                // Unclosed: only where the model set it off as a command.
                let commaAfter = mark.hasSuffix(",") || mark.hasSuffix(":")
                let capitalAfter = words[c].text.first?.isUppercase == true
                // "Quote Shakespeare directly": a name after it makes it the verb.
                let verb = capitalAfter && !commaAfter && Quotes.name(words.text(c - 1, min(words.count, c + 4)))
                guard idiom || (sentence && (commaAfter || capitalAfter) && !verb) || (paused && commaAfter) else {
                    out.append(words[i].text)
                    i += 1
                    continue
                }
                var j = c
                var cut = false
                while j < words.count {
                    if j > c, start(j) != nil { cut = true; break }
                    let w = words[j].text
                    inner.append(w)
                    j += 1
                    if let p = w.last, sentence ? ".?!".contains(p) : ",.;:?!".contains(p) { break }
                }
                // Cut short by the next quote: "quote, dog or quote unquote, fruit".
                if cut, let last = inner.last.map { Word($0).bare }, last == "or" || last == "and", inner.count > 1 {
                    inner.removeLast()
                    j -= 1
                }
                // Mid-sentence "his quote unquote friends arrived late": the
                // quote is the noun phrase, up to a verb or a preposition.
                if prefix || (idiom && !sentence) {
                    // "Scare quotes are overused": no noun phrase, no quote.
                    let keep = prefix ? Quotes.phrase(words, c, inner.count) : max(1, Quotes.phrase(words, c, inner.count))
                    if keep == 0 { out.append(words[i].text); i += 1; continue }
                    if keep < inner.count { inner = Array(inner.prefix(keep)); j = c + keep }
                }
                guard inner.count <= maxWords else { out.append(words[i].text); i += 1; continue }
                if let last = inner.last, let p = last.last, !p.isLetter, !p.isNumber, !(sentence && ".?!".contains(p)) {
                    trail = String(last.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
                    inner[inner.count - 1] = String(last.dropLast(trail.count))
                }
                next = j
            }
            var body = inner.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            while let last = body.last, ",;:".contains(last) { body.removeLast() }
            guard !body.isEmpty else { out.append(words.text(i, next)); i = next; continue }
            // "quote I'm done. Unquote." keeps one full stop, inside.
            if trail == ".", let last = body.last, ".?!".contains(last) { trail = "" }
            // Direct speech ends inside the quote: `She said, "I agree."`
            if trail.hasPrefix(".") || trail == ",.", paused, Delimiters.speech.contains(words[i - 1].bare),
               let last = body.last, !".?!".contains(last) {
                body += "."
                trail = String(trail.drop { $0 == "," || $0 == "." })
            }
            if paused { Delimiters.settlePauses(&out, trail: &trail, next: words.bare(next), anyOpening: true) }
            out.append("\"\(body)\"\(trail)")
            i = next
        }
        return out.joined(separator: " ")
    }
}
