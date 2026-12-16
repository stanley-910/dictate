import Foundation

/// Spoken colons and semicolons: "three things colon first" -> "three
/// things: first", "it works semicolon however" -> "it works; however". The
/// model writes the words, not the marks. Between numbers a colon closes up:
/// "3 colon 1" -> "3:1", "three colon one" -> "3:1", "1 colon 2 colon 3" -> "1:2:3". The noun stays a word: "a semicolon at the end",
/// "the colon", "double colon", "colon cancer".
enum Punctuation {
    private static let determiners = "a|an|the|this|that|my|your|his|her|our|their|one|each|every|no|double|any"
    /// After "colon", words that make it the noun: "colon cancer", "colon notation".
    private static let nounsAfter = "cancer|cleanse|polyps?|health|surgery|anatomy|notation|syntax|separator|operator|delimited|separated"
    private static let pattern = try! NSRegularExpression(
        // A digit after is only looked at, so "1 colon 2 colon 3" chains.
        pattern: #"(\d)?[ ]?[,.]?[ ]?(?<!\b(?:"# + determiners + #") )(?<![\w-])(?<!\bsemi[ -])\b(semi[ -]?colon|colon)\b(?!s\b)(?![ ](?:"# + nounsAfter + #")\b)[,.]?(?:[ ](?=(\d)))?"#,
        options: [.caseInsensitive])
    private static let small = "zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"
    /// A spelled ratio: "three colon one" -> "3 colon 1", for the pattern to close up.
    private static let ratio = try! NSRegularExpression(
        pattern: #"\b("# + small + #")(,? colon,? )(?=("# + small + #")\b)"#, options: [.caseInsensitive])

    /// The model's own "(colon):" for a spoken colon: "Validity (colon): Factor" -> "Validity: Factor".
    private static let wrapped = try! NSRegularExpression(
        pattern: #" ?\((semi[ -]?colon|colon)\) ?[:;]? ?"#, options: [.caseInsensitive])
    /// Words that mention "colon" rather than say it, when a sentence ends after it: "I said colon."
    private static let mentions: Set<String> = ["said", "say", "says", "saying", "called", "word"]

    /// A filler the model leaves out can leave its commas behind: "Also, um, I
    /// think" -> "Also,, I think", "Also, um. Why" -> "Also,. Why". Doubled
    /// commas become one, and a comma before a mark that ends a sentence goes;
    /// a ",..." trail-off and a mark that starts a word ("!6.2") stay.
    private static let doubled = try! NSRegularExpression(pattern: #",(?:[ ]*,)+"#)
    private static let beforeEnd = try! NSRegularExpression(pattern: #",[ ]*([.?!])(?=$|[\s"')\]])"#)

    static func strayCommas(_ text: String) -> String {
        var out = doubled.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ",")
        out = beforeEnd.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1")
        return out
    }

    /// `numbers`: spelled ratios become digits ("three colon one" -> "3:1");
    /// off in Writing Mode, which writes numbers as said.
    static func apply(_ text: String, numbers: Bool = true) -> String {
        var text = numbers ? ratios(text) : text
        for m in wrapped.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let ns = text as NSString
            let mark = ns.substring(with: m.range(at: 1)).lowercased().hasPrefix("semi") ? ";" : ":"
            let space = m.range.location + m.range.length < ns.length ? " " : ""
            text = ns.replacingCharacters(in: m.range, with: mark + space)
        }
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let mark = ns.substring(with: match.range(at: 2)).lowercased().hasPrefix("semi") ? ";" : ":"
            let before = match.range(at: 1), after = match.range(at: 3)
            let wordEnd = match.range(at: 2).location + match.range(at: 2).length
            let next = wordEnd < ns.length ? ns.substring(with: NSRange(location: wordEnd, length: 1)) : "."
            let previous = ns.substring(to: match.range(at: 2).location)
                .split(separator: " ").last.map { $0.lowercased() } ?? ""
            if ".?!".contains(next), mentions.contains(previous) { continue }
            var replacement: String
            if mark == ":", before.location != NSNotFound, after.location != NSNotFound {
                replacement = ns.substring(with: before) + ":"
            } else {
                replacement = (before.location != NSNotFound ? ns.substring(with: before) : "") + mark
                // Start of the text: nothing for the mark to follow.
                if before.location == NSNotFound, match.range.location == 0 { continue }
                if after.location != NSNotFound { replacement += " " }
            }
            out.replaceCharacters(in: match.range, with: replacement)
        }
        return out as String
    }

    /// "three colon one" -> "3 colon 1", and on along a chain.
    private static func ratios(_ text: String) -> String {
        let ns = text as NSString
        var marks: [(NSRange, String)] = []
        for m in ratio.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // Only after "ratio", or on along a chain: "Step two colon three eggs" is a label.
            let before = ns.substring(to: m.range.location).lowercased().split(separator: " ").suffix(4)
            guard before.contains(where: { $0.hasPrefix("ratio") }) || before.last?.hasPrefix("colon") == true else { continue }
            // Not part of a bigger number: "twenty-one colon three", "three colon one hundred".
            let end = m.range(at: 3).location + m.range(at: 3).length
            let after = ns.substring(from: end).lowercased()
            if ns.substring(to: m.range.location).hasSuffix("-") || after.hasPrefix("-")
                || after.hasPrefix(" hundred") || after.hasPrefix(" thousand") { continue }
            for g in [1, 3] {
                let r = m.range(at: g)
                if let n = Units.value(ns.substring(with: r)), !marks.contains(where: { $0.0 == r }) {
                    marks.append((r, String(n)))
                }
            }
        }
        let out = NSMutableString(string: text)
        for (r, n) in marks.sorted(by: { $0.0.location > $1.0.location }) { out.replaceCharacters(in: r, with: n) }
        return out as String
    }
}
