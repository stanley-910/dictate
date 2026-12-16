import Foundation

/// Spoken layout: "bullet sort, bullet scan" -> "- sort\n- scan", "number 1
/// sort, number 2 scan" -> "1. sort\n2. scan", "new line" and "new
/// paragraph". The model writes these as plain words with commas or periods
/// around them, so the triggers are words, guarded so prose keeps them.
enum Layout {
    private enum Kind: Equatable {
        case bullet, number(Int), line, paragraph
        var isItem: Bool { if case .bullet = self { true } else if case .number = self { true } else { false } }
    }

    /// A trigger found at `start`, `length` words long.
    private struct Trigger { var kind: Kind; var start: Int; var length: Int }

    /// Words before a trigger that make it a noun: "a new line", "the next
    /// bullet", "print new line".
    static let before: Set<String> = [
        "a", "an", "the", "this", "that", "each", "every", "another", "one", "my", "your", "our", "their",
        "his", "her", "its", "per", "of", "on", "in", "with", "without", "by", "for", "to", "no", "any",
        "which", "first", "last", "add", "adds", "insert", "inserts", "start", "starts", "print", "prints",
        "begin", "use", "uses", "need", "needs", "put", "puts", "emit", "emits", "write", "writes",
        "trailing", "blank", "empty", "extra", "single", "double", "strip", "strips", "trim", "trims", "remove", "removes", "split", "splits", "escape",
    ]
    /// Words after a trigger that make it a noun: "bullet points are",
    /// "new line character", "number 1 is speed".
    static let after: Set<String> = [
        "is", "are", "was", "were", "will", "would", "has", "had", "should", "points", "proof", "hole",
        "holes", "wound", "wounds", "train", "journal", "journals", "hit", "hits", "of", "character",
        "characters", "char", "chars", "in", "at", "after", "before", "between", "reason", "priority",
        "cinema", "handling", "formatting", "style", "styles", "spacing", "normalization", "escaping",
        "escapes", "conversion", "endings", "ending", "separated", "delimited",
    ]

    static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                          "eight": 8, "nine": 9, "ten": 10]

    /// With `capitalize`, each new line or item starts with a capital, as
    /// typed; off for `casing: "lower"`.
    /// `breaksOnly`: just "new line" and "new paragraph", no lists (Writing Mode).
    static func apply(_ text: String, capitalize: Bool = true, breaksOnly: Bool = false) -> String {
        let words = Words(text)
        var found: [Trigger] = []
        // A trigger inside quotes is the word itself: "bullet lists".
        var quoted = Array(repeating: false, count: words.count)
        var open = false
        for k in words.indices {
            let marks = words[k].text.filter { $0 == "\"" }.count
            quoted[k] = open || marks > 0
            if marks % 2 == 1 { open.toggle() }
        }
        var i = 0
        while i < words.count {
            if !quoted[i], let t = trigger(words, i) {
                found.append(t)
                i += t.length
            } else {
                i += 1
            }
        }
        // A list is two items or more, so "the bullet hit" or "number 1
        // priority" alone is prose; numbered items count up from 1. One
        // bullet that opens the dictation is an item dictated on its own.
        if breaksOnly { found.removeAll { $0.kind != .line && $0.kind != .paragraph } }
        let bullets = found.filter { $0.kind == .bullet }
        if bullets.count < 2, bullets.first?.start != 0 { found.removeAll { $0.kind == .bullet } }
        found = numbered(found, words)
        guard !found.isEmpty else { return text }

        let piece = words.text
        var out = piece(0, found[0].start)
        var inList = false
        for (k, t) in found.enumerated() {
            let end = k + 1 < found.count ? found[k + 1].start : words.count
            var body = piece(t.start + t.length, end)
            // Punctuation the model put after the trigger: "Number 1, sort".
            let lastWord = words[t.start + t.length - 1].text
            if let p = lastWord.last, !p.isLetter, !p.isNumber { body = String(p) + body }
            body = String(body.drop { ",.:;".contains($0) || $0 == " " })
            if t.kind.isItem, k + 1 < found.count, found[k + 1].kind.isItem {
                // "bullet green and bullet blue", "Scan. And number three":
                // the "and" joins the items, so it goes with the list.
                body = withoutJoiner(body)
            }
            if capitalize, let first = body.first, first.isLowercase, !CodeNotation.startsWithCode(body) {
                body = first.uppercased() + body.dropFirst()
            }
            out = trimEnd(out)
            switch t.kind {
            case .line:
                out += "\n" + body
            case .paragraph:
                out += "\n\n" + body
                inList = false
            case .bullet, .number:
                // An item is a fragment: no period of its own, unless it
                // holds more sentences than one ("Buy milk. Go home.").
                let sentences = body.range(of: #"[.?!] \p{Lu}"#, options: .regularExpression) != nil
                if body.hasSuffix("."), !body.hasSuffix(".."), !sentences { body.removeLast() }
                if !inList, let last = out.last, last.isLetter || last.isNumber { out += ":" }
                let mark: String
                if case .number(let n) = t.kind { mark = "\(n). " } else { mark = "- " }
                out += (out.isEmpty || out.hasSuffix("\n") ? "" : "\n") + mark + body
                inList = true
            }
        }
        return out
    }

    /// Keeps the numbered items that count up, from 1 after each new
    /// paragraph. A list is two items or more, except at the start of the
    /// dictation: "Number one, cues." is one item dictated on its own, and
    /// "Number three, ..." goes on with a list from the last dictation.
    private static func numbered(_ found: [Trigger], _ words: Words) -> [Trigger] {
        var keep = Array(repeating: true, count: found.count)
        var segment: [Int] = []
        var next = 1
        func close() {
            defer { segment = []; next = 1 }
            guard !segment.isEmpty else { return }
            let lone = segment.count == 1 && found[segment[0]].start == 0
            if case .number(let n) = found[segment[0]].kind, lone,
               n == 1 || !words[found[segment[0]].start + 1].endsWord {
                // One item at the start: kept.
            } else if segment.count < 2 {
                for k in segment { keep[k] = false }
            }
        }
        for (k, t) in found.enumerated() {
            switch t.kind {
            case .paragraph:
                close()
            case .number(let n):
                if t.start == 0 { next = n }
                if n == next { segment.append(k); next += 1 } else { keep[k] = false }
            default:
                break
            }
        }
        close()
        return found.indices.filter { keep[$0] }.map { found[$0] }
    }

    /// The body without an "and" or "or" at its end ("Scan. And,"), nor
    /// the mark before it. A body that is only the word keeps it: "- AND".
    private static func withoutJoiner(_ body: String) -> String {
        let trimmed = String(body.reversed().drop { " .,;:!?".contains($0) }.reversed())
        for joiner in [" and", " or"] where trimmed.lowercased().hasSuffix(joiner) {
            return trimEnd(String(trimmed.dropLast(joiner.count)))
        }
        return body
    }

    /// Strips the spaces and the comma or semicolon before a trigger.
    private static func trimEnd(_ s: String) -> String {
        var s = s
        while let last = s.last, last == " " || last == "," || last == ";" { s.removeLast() }
        return s
    }

    private static func trigger(_ words: Words, _ i: Int) -> Trigger? {
        // A comma or period before the trigger marks a new clause, so the
        // word before it says nothing.
        if i > 0, words[i - 1].text.last?.isLetter == true, before.contains(words[i - 1].bare) { return nil }
        func at(_ k: Int) -> String? { words.bare(i + k) }
        // Only the trigger's last word may carry punctuation: "new, line" is prose.
        func clean(_ n: Int) -> Bool { (0..<(n - 1)).allSatisfy { words[i + $0].text.last?.isLetter == true } }
        var t: Trigger?
        if at(0) == "bullet" {
            t = Trigger(kind: .bullet, start: i, length: 1)
        } else if i == 0, at(0) == "bullets", let p = words[0].text.last, ",:.".contains(p) {
            // The model hears a lone "bullet" as "Bullets:" when it opens the dictation.
            t = Trigger(kind: .bullet, start: i, length: 1)
        } else if at(0) == "new" || at(0) == "next", at(1) == "bullet", clean(2) {
            t = Trigger(kind: .bullet, start: i, length: 2)
        } else if at(0) == "new", at(1) == "line", clean(2) {
            t = Trigger(kind: .line, start: i, length: 2)
        } else if at(0) == "newline" {
            // The model writes "Dear Sam Newline Thanks" as often as "new line".
            t = Trigger(kind: .line, start: i, length: 1)
        } else if at(0) == "new", at(1) == "paragraph", clean(2) {
            t = Trigger(kind: .paragraph, start: i, length: 2)
        } else if at(0) == "number", let w = at(1), let n = numbers[w] ?? Int(w), clean(2) {
            t = Trigger(kind: .number(n), start: i, length: 2)
        }
        guard var t else { return nil }
        // "bullet point" is the same trigger.
        if t.kind == .bullet, at(t.length) == "point", words[i + t.length - 1].text.last?.isLetter == true { t.length += 1 }
        // Something must follow, and not a word that makes it a noun.
        // A new line may end the text, so the next dictation starts on its own line.
        guard let follow = at(t.length) else { return t.kind == .line || t.kind == .paragraph ? t : nil }
        let last = words[i + t.length - 1].text.last!
        if last.isLetter || last.isNumber, after.contains(follow) { return nil }
        return t
    }
}
