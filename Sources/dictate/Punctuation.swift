import Foundation

/// Spoken colons and semicolons: "three things colon first" -> "three
/// things: first", "it works semicolon however" -> "it works; however". The
/// model writes the words, not the marks. Between numbers a colon closes up:
/// "3 colon 1" -> "3:1". The noun stays a word: "a semicolon at the end",
/// "the colon", "double colon", "colon cancer".
enum Punctuation {
    private static let determiners = "a|an|the|this|that|my|your|his|her|our|their|one|each|every|no|double|any"
    private static let pattern = try! NSRegularExpression(
        pattern: #"(\d)?[ ]?[,.]?[ ]?(?<!\b(?:"# + determiners + #") )(?<![\w-])\b(semi[ -]?colon|colon)\b(?!s\b)(?![ ](?:cancer|cleanse|polyps?|health|surgery)\b)[,.]?(?:[ ](\d))?"#,
        options: [.caseInsensitive])

    static func apply(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let mark = ns.substring(with: match.range(at: 2)).lowercased().hasPrefix("semi") ? ";" : ":"
            let before = match.range(at: 1), after = match.range(at: 3)
            var replacement: String
            if mark == ":", before.location != NSNotFound, after.location != NSNotFound {
                replacement = ns.substring(with: before) + ":" + ns.substring(with: after)
            } else {
                replacement = (before.location != NSNotFound ? ns.substring(with: before) : "") + mark
                // Start of the text: nothing for the mark to follow.
                if before.location == NSNotFound, match.range.location == 0 { continue }
                if after.location != NSNotFound { replacement += " " + ns.substring(with: after) }
            }
            out.replaceCharacters(in: match.range, with: replacement)
        }
        return out as String
    }
}
