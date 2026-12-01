import Foundation

/// Spoken quote marks: "quote blank slate unquote" -> `"blank slate"`. The
/// model writes the words, not the marks. A quote needs its end word
/// ("unquote", "end quote", "close quote"): without one there is no telling
/// where it stops, and a lone "quote" is often just the noun.
enum Quotes {
    /// The most words a quote may hold; a longer stretch is more likely a
    /// "quote" and an "unquote" that do not belong together.
    static let maxWords = 40

    // A "quote" after "a", "the", "my" and the like is the noun ("a quote
    // from them", "the end of the quote"), never a mark.

    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![\w-])(?<!end )(?<!close )(?<!\b(?:a|an|the|this|that|my|your|his|her|our|their) )(?:open[ -])?quote\b[,:]?\s+(?!unquote\b)(.+?)[,;:]?\s+(?:unquote|(?:end|close)[ -]quotes?|end of (?:the )?quote)\b([.,!?;:]?)"#,
        options: [.caseInsensitive])

    static func apply(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        // From the end, so earlier ranges still point at the same text.
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            var inner = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            while let last = inner.last, ",;:".contains(last) { inner.removeLast() }
            guard !inner.isEmpty, inner.split(separator: " ").count <= maxWords else { continue }
            var after = ns.substring(with: match.range(at: 2))
            // "quote I'm done. Unquote." keeps one full stop, inside.
            if after == ".", let last = inner.last, ".?!".contains(last) { after = "" }
            out.replaceCharacters(in: match.range, with: "\"\(inner)\"\(after)")
        }
        return out as String
    }
}
