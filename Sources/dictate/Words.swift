import Foundation

/// One word of a transcript as the command rules read it: the text between
/// two spaces, split into the punctuation before it, its core and the
/// punctuation after. "parentheses," and "parentheses" are the same word,
/// one with a pause after it.
struct Word {
    let text: String
    let lead: String
    let core: String
    let trail: String

    init(_ text: String) {
        self.text = text
        var s = text[...]
        var lead = "", trail = ""
        while let c = s.first, c.isPunctuation || c.isSymbol { lead.append(c); s = s.dropFirst() }
        while let c = s.last, c.isPunctuation || c.isSymbol { trail.insert(c, at: trail.startIndex); s = s.dropLast() }
        self.lead = lead
        self.core = String(s)
        self.trail = trail
    }

    /// The core in lowercase: what a command is matched against.
    var bare: String { core.lowercased() }
    /// Nothing after the word: "new line" is a command, "new, line" is not.
    var endsWord: Bool { text.last.map { $0.isLetter || $0.isNumber } ?? false }
    /// The model's comma for a pause after the word.
    var paused: Bool { trail.hasSuffix(",") }
    /// A full stop, question or exclamation mark after the word.
    var endsSentence: Bool { trail.contains { ".?!".contains($0) } }
}

/// A transcript split on spaces, the one way every command rule reads it.
struct Words {
    let items: [Word]

    init(_ text: String) {
        items = text.split(separator: " ", omittingEmptySubsequences: false).map { Word(String($0)) }
    }

    var count: Int { items.count }
    var indices: Range<Int> { items.indices }
    subscript(_ k: Int) -> Word { items[k] }

    /// The bare word at `k`, nil past either end.
    func bare(_ k: Int) -> String? { k >= 0 && k < items.count ? items[k].bare : nil }

    /// Whether the word at `k` opens a sentence.
    func opensSentence(_ k: Int) -> Bool { k == 0 || items[k - 1].endsSentence }

    /// The words from `from` up to `to`, as written.
    func text(_ from: Int, _ to: Int) -> String {
        from < to ? items[from..<to].map(\.text).joined(separator: " ") : ""
    }
}

/// Spans a rule has settled, hidden from the rules after it. A quoted
/// command ("bullet", "new line", "slash") is the word being talked about,
/// so no later rule may act on it. Each span becomes one opaque word until
/// `restore`.
enum Literals {
    /// Not U+E000, which is the paste marker.
    static let open: Character = "\u{E010}", close: Character = "\u{E011}"

    /// Words that are spoken commands, or parts of one.
    static let commandWords: Set<String> = [
        "bullet", "bullets", "point", "next", "new", "line", "newline", "paragraph", "number",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "slash", "forward", "back", "backslash", "colon", "semicolon", "semi", "double", "dot", "dash", "hyphen",
        "underscore", "comma", "period", "question", "mark", "percent",
        "paren", "parens", "parent", "parenthesis", "parentheses", "bracket", "brackets", "square",
        "brace", "braces", "curly", "quote", "quotes", "unquote", "open", "close", "end", "scare", "in",
    ]

    /// Words that are a command only with another: a quoted "one" or "end" is just the word.
    private static let partial: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "in", "point", "line", "mark", "back", "next", "new", "end", "open", "close",
    ]

    /// Quote marks pair up in order: the first with the second, and so on.
    private static let quoted = try! NSRegularExpression(pattern: #""[^"\n]+""#)

    /// The text with each settled span swapped for a placeholder, and the spans.
    static func protect(_ text: String) -> (String, [String]) {
        // Text that holds a placeholder mark already is left as it is.
        guard !text.contains(open), !text.contains(close) else { return (text, []) }
        let ns = text as NSString
        var saved: [String] = []
        let out = NSMutableString(string: text)
        for m in quoted.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let span = ns.substring(with: m.range)
            // Only a quote that is all command words: "home slash notes" is still a path.
            let words = Words(String(span.dropFirst().dropLast())).items.map(\.bare)
            guard words.count <= 3, words.allSatisfy(commandWords.contains),
                  words.count > 1 || !partial.contains(words[0]) else { continue }
            out.replaceCharacters(in: m.range, with: "\(open)\(saved.count)\(close)")
            saved.append(span)
        }
        return (out as String, saved)
    }

    /// The text with every placeholder swapped back for its span.
    static func restore(_ text: String, _ saved: [String]) -> String {
        guard !saved.isEmpty else { return text }
        var out = text
        for (k, span) in saved.enumerated() { out = out.replacingOccurrences(of: "\(open)\(k)\(close)", with: span) }
        return out
    }
}

/// The spoken names of paired marks, one table for Quotes and CodeNotation:
/// "open paren", "open square bracket", "open quotes"; "close paren", "end
/// bracket", and "and paren" as the model often hears "end".
enum Delimiters {
    enum Kind { case quote, paren, bracket, brace }

    static let names: [String: Kind] = [
        "quote": .quote, "quotes": .quote,
        "paren": .paren, "parens": .paren, "parent": .paren, "parenthesis": .paren, "parentheses": .paren,
        "bracket": .bracket, "brackets": .bracket, "brace": .brace, "braces": .brace,
    ]
    /// The word that may come first: "square bracket", "curly brace".
    static let qualifiers: [String: Kind] = ["square": .bracket, "curly": .brace, "round": .paren]

    static func marks(_ kind: Kind) -> (String, String) {
        switch kind {
        case .quote: ("\"", "\"")
        case .paren: ("(", ")")
        case .bracket: ("[", "]")
        case .brace: ("{", "}")
        }
    }

    /// The mark named at `k` and how many words name it: "paren", "square bracket".
    static func name(_ w: Words, _ k: Int) -> (Kind, Int)? {
        guard let word = w.bare(k) else { return nil }
        if let kind = qualifiers[word], w[k].endsWord, let next = w.bare(k + 1), names[next] == kind { return (kind, 2) }
        return names[word].map { ($0, 1) }
    }

    /// After these the comma before a mark is the sentence's own: "She said, quote, ...".
    static let speech: Set<String> = ["said", "says", "say", "asked", "asks", "ask", "wrote", "writes", "write",
                                      "replied", "replies", "answered", "answers", "told", "tells", "goes", "went",
                                      "thought", "thinks", "judge", "judged", "judges", "yelled", "shouted"]
    /// Before these the comma after a mark starts a clause: `"fine", but I disagree`.
    static let clauseStarts: Set<String> = ["but", "yet", "so", "though", "although", "which", "who", "whereas", "while"]

    /// Words that open a sentence with a comma of their own: "Also, ".
    static let introductions: Set<String> = [
        "also", "however", "so", "then", "now", "well", "yes", "no", "okay", "ok", "first", "second", "third",
        "finally", "anyway", "actually", "basically", "honestly", "again", "instead", "meanwhile", "otherwise",
        "still", "plus", "and", "but", "or", "today", "yesterday", "tomorrow", "sometimes", "usually", "often",
        "personally", "ideally", "unfortunately", "fortunately", "sorry", "thanks", "please", "hey", "hi", "like",
    ]
    /// The inside of a pair that makes it prose: "open quotes and close quotes".
    static let notInside: Set<String> = ["and", "or", "with", "to", "versus", "vs", "then", "from", "nor"]

    /// Settles the model's pause commas either side of a mark it set off
    /// with them: `out.last` is the word before, `trail` what follows the
    /// close, `next` the word after that. "recognizing, quote, nurse,
    /// unquote, faster" -> `recognizing "nurse" faster`. A comma the sentence
    /// needs stays: after an opening word ("Also, (helpful)"), after a
    /// speech verb ("She said, "), and before a clause (`"fine", but`).
    /// With `anyOpening`, any one word opening the sentence keeps its comma
    /// (`Remember, "new line"`); without, only an introduction does.
    static func settlePauses(_ out: inout [String], trail: inout String, next: String?, anyOpening: Bool = false) {
        guard let before = out.last, before.count > 1, before.hasSuffix(",") else { return }
        // "Also," opening a sentence; not "Dogs, (mostly) bark".
        let opening = out.count == 1 || out[out.count - 2]
            .reversed().drop { "\"')]".contains($0) }.first.map { ".?!\n".contains($0) } == true
        let intro = opening && (anyOpening || introductions.contains(Word(before).bare))
        if !intro, !speech.contains(Word(before).bare) { out[out.count - 1].removeLast() }
        if trail.hasPrefix(","), !(next.map(clauseStarts.contains) ?? false) { trail.removeFirst() }
    }

    /// "open" and a name at `i`: the kind and how many words.
    static func opener(_ w: Words, _ i: Int) -> (Kind, Int)? {
        guard w.bare(i) == "open", w[i].endsWord, let (kind, n) = name(w, i + 1) else { return nil }
        return (kind, n + 1)
    }

    /// A close of `kind` at `j`, and how many words.
    static func closer(_ w: Words, _ j: Int, _ kind: Kind) -> Int? {
        guard let word = w.bare(j), w[j].endsWord || j + 1 >= w.count else { return nil }
        // "and quote" is too often prose to close a quote.
        guard word == "close" || word == "end" || (word == "and" && kind != .quote) else { return nil }
        guard let (named, n) = name(w, j + 1), named == kind else { return nil }
        return n + 1
    }
}
