import Foundation
import NaturalLanguage

/// The serial comma: "apples, pears and plums" -> "apples, pears, and
/// plums", "cooked, cleaned or slept" -> "cooked, cleaned, or slept". The
/// model leaves it out. A comma that only ends an opening phrase is not a
/// list, so the words either side of "and" must match the word before the
/// comma: all nouns or adjectives, or all verbs. "Yesterday, I went home
/// and slept", "If it works, ship it and tell me" and "Today, apples and
/// pears are cheap" stay as they are.
enum OxfordComma {
    private enum Kind { case nominal, verb }

    private struct Token {
        let range: Range<String.Index>
        let word: String
        let tag: NLTag?
        var isWord: Bool { tag != .punctuation && tag != .sentenceTerminator && tag != .openQuote
            && tag != .closeQuote && tag != .openParenthesis && tag != .closeParenthesis && tag != .dash
            && tag != .otherPunctuation && tag != .wordJoiner }
    }

    /// An opening clause, not a first item: "if it works, ship it and ...".
    private static let subordinators: Set<String> = [
        "if", "when", "whenever", "once", "after", "before", "because", "since", "while", "although",
        "though", "unless", "until", "as", "whether", "where", "so",
    ]
    /// An opening time or aside: "today, apples and pears ...", "last week, ...".
    private static let openers: Set<String> = [
        "yesterday", "today", "tomorrow", "tonight", "now", "then", "morning", "afternoon", "evening",
        "night", "week", "weekend", "month", "year", "monday", "tuesday", "wednesday", "thursday",
        "friday", "saturday", "sunday", "later", "earlier", "first", "second", "third", "finally",
        "also", "again", "anyway", "however", "instead", "meanwhile", "otherwise", "overall",
        "honestly", "basically", "actually", "personally", "ideally", "unfortunately", "fortunately",
        "sorry", "thanks", "please", "yes", "no", "okay", "ok", "well", "sure", "right", "hey", "hi",
    ]

    /// A numbered label before the comma: "number one, ...", "step two, ...".
    private static let labels: Set<String> = [
        "number", "step", "point", "part", "item", "option", "reason", "rule", "phase", "stage", "tip", "section",
    ]

    static func apply(_ text: String) -> String {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var tokens: [Token] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace]) { tag, range in
            tokens.append(Token(range: range, word: text[range].lowercased(), tag: tag))
            return true
        }
        var inserts: [String.Index] = []
        for (i, conj) in tokens.enumerated() where conj.word == "and" || conj.word == "or" {
            if let at = commaBefore(i, tokens) { inserts.append(at) }
        }
        var out = text
        for at in inserts.reversed() { out.insert(",", at: at) }
        return out
    }

    /// Where the missing comma goes before the conjunction at `c`, if it ends a list.
    private static func commaBefore(_ c: Int, _ t: [Token]) -> String.Index? {
        guard c > 0, t[c - 1].isWord, c + 1 < t.count else { return nil }
        // The item before "and": a few words back to a comma.
        var comma = c - 1
        while comma >= 0, t[comma].isWord { comma -= 1 }
        let item = Array(t[(comma + 1)..<c])
        guard comma >= 1, t[comma].word == ",", (1...4).contains(item.count), t[comma - 1].isWord,
              !item.contains(where: { $0.word == "and" || $0.word == "or" }) else { return nil }
        // The item after "and", past any "the" or "some".
        var next = c + 1
        while next < t.count, t[next].tag == .determiner { next += 1 }
        guard next < t.count, t[next].isWord else { return nil }
        // The words from the start of the clause up to the first comma.
        var start = comma - 1
        while start > 0, t[start - 1].isWord { start -= 1 }
        let opening = Array(t[start..<comma])
        if let first = opening.first, subordinators.contains(first.word) { return nil }
        if opening.count <= 3, let last = opening.last, openers.contains(last.word) { return nil }
        // "Number one, reliability and validity": a label, not a first item.
        if opening.count == 2, labels.contains(opening[0].word) { return nil }
        // A first item has no "and" of its own: in "pair by relationships
        // and functions, cows and grass" the comma ends a clause.
        if opening.contains(where: { $0.word == "and" || $0.word == "or" }) { return nil }

        // "In Paris, dogs and cats": an opening phrase, not a first item.
        if opening.first?.tag == .preposition { return nil }
        // "both positive and negative" is one pair, not the end of a list.
        if ["both", "either", "neither", "between"].contains(item[0].word) { return nil }
        // "sexual or emotional abuse": two words before one noun.
        if item.last!.tag == .adjective, t[next].tag == .adjective, next + 1 < t.count,
           t[next + 1].tag == .noun { return nil }

        guard let kind = kind(t[comma - 1]), kind == self.kind(item.last!), kind == self.kind(t[next]) else { return nil }
        switch kind {
        case .nominal:
            guard item.allSatisfy({ self.kind($0) == .nominal || $0.tag == .determiner }) else { return nil }
        case .verb:
            guard self.kind(item[0]) == .verb, !item.contains(where: { $0.tag == .pronoun && $0.word != "it" }) else { return nil }
        }
        return t[c - 1].range.upperBound
    }

    private static func kind(_ token: Token) -> Kind? {
        if token.word.count > 4, token.word.hasSuffix("ing") { return .nominal }
        switch token.tag {
        case .noun, .adjective, .number, .otherWord: return .nominal
        case .verb: return .verb
        default: return nil
        }
    }
}
