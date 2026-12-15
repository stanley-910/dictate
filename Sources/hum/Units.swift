import Foundation

/// Units a technical writer abbreviates, after a number: "5 megabytes" ->
/// "5 MB", "200 milliseconds" -> "200 ms", "100 megabits per second" ->
/// "100 Mbps", "3 gigahertz" -> "3 GHz", spelled too: "five milliseconds" -> "5 ms". Seconds, minutes, hours, bytes and
/// bits stay words ("wait 5 minutes"), and so does a unit with no number
/// before it ("a few megabytes"). What the model abbreviates itself gets a
/// space: "4MB" -> "4 MB". A percent after a number, spelled or not, is the
/// sign: "five percent" -> "5%", "twenty-five percent" -> "25%", "3.5
/// percent" -> "3.5%"; "a few percent" and "what percent" stay words.
enum Units {
    /// Spoken prefix + unit, singular; "s" may follow.
    static let spoken: [(String, String)] = [
        ("kilobyte", "KB"), ("megabyte", "MB"), ("gigabyte", "GB"), ("terabyte", "TB"), ("petabyte", "PB"),
        ("kibibyte", "KiB"), ("mebibyte", "MiB"), ("gibibyte", "GiB"), ("tebibyte", "TiB"),
        ("millisecond", "ms"), ("microsecond", "µs"), ("nanosecond", "ns"),
        ("hertz", "Hz"), ("kilohertz", "kHz"), ("megahertz", "MHz"), ("gigahertz", "GHz"),
    ]
    /// Rates, which only abbreviate with "per second".
    static let rates: [(String, String)] = [
        ("kilobit", "kbps"), ("megabit", "Mbps"), ("gigabit", "Gbps"),
        ("kilobyte", "KB/s"), ("megabyte", "MB/s"), ("gigabyte", "GB/s"),
    ]

    private static let number = #"(\d+(?:[.,]\d+)*)"#

    static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                       "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
                       "seventeen", "eighteen", "nineteen"]
    static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    /// "twenty five" -> 25, "one hundred and fifty" -> 150; nil unless the
    /// words make one number as it is said: "five six" and "hundred
    /// hundred" are two numbers, or none.
    static func value(_ words: String) -> Int? {
        enum Last { case start, a, digit, teen, tens, hundred, thousand, and }
        var total = 0, current = 0
        var last = Last.start
        var sawThousand = false
        for w in words.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init) {
            if let n = ones.firstIndex(of: w) {
                switch (n, last) {
                case (0, .start): last = .digit
                case (1...9, .start), (1...9, .tens), (1...9, .hundred), (1...9, .thousand), (1...9, .and): last = .digit
                case (10...19, .start), (10...19, .hundred), (10...19, .thousand), (10...19, .and): last = .teen
                default: return nil
                }
                current += n
            } else if let n = tens.firstIndex(of: w), n > 1 {
                guard [.start, .hundred, .thousand, .and].contains(last) else { return nil }
                current += n * 10
                last = .tens
            } else if w == "hundred" {
                guard [.start, .a, .digit, .teen].contains(last), current < 100 else { return nil }
                current = max(current, 1) * 100
                last = .hundred
            } else if w == "thousand" {
                guard !sawThousand, last != .and else { return nil }
                total = max(current, 1) * 1000
                current = 0
                sawThousand = true
                last = .thousand
            } else if w == "and" {
                guard last == .hundred || last == .thousand else { return nil }
                last = .and
            } else if w == "a" {
                guard last == .start else { return nil }
                last = .a
            } else {
                return nil
            }
        }
        guard last != .and, last != .a, last != .start else { return nil }
        return total + current
    }

    /// A number in words: "twenty five", "one hundred and fifty", "a hundred".
    /// "and" only after hundred or thousand: "five and ten" is a range, not 15.
    private static let spelled: String = {
        let word = (ones + tens.filter { !$0.isEmpty } + ["hundred", "thousand"]).joined(separator: "|")
        return "(?:(?:" + word + ")(?:(?:[ -]|(?<=hundred|thousand)[ ]and[ ])(?:" + word + "))*|a[ ](?:hundred|thousand))"
    }()

    private static let percent: NSRegularExpression = {
        let digits = #"\d+(?:[.,]\d+)*"#
        return try! NSRegularExpression(
            pattern: #"\b(?:("# + digits + ")|(" + spelled + #")(?:[ ]point[ ]("# + spelled + "))?)" + #"[ ]?(?:per[ ]?cent)\b"#,
            options: [.caseInsensitive])
    }()

    /// "five percent" -> "5%", "12 percent" -> "12%", "two point five percent" -> "2.5%".
    static func percents(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for m in percent.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            var number: String
            if m.range(at: 1).location != NSNotFound {
                number = ns.substring(with: m.range(at: 1))
            } else {
                guard let whole = value(ns.substring(with: m.range(at: 2))) else { continue }
                number = String(whole)
                if m.range(at: 3).location != NSNotFound {
                    // Each digit after "point" is said alone: "two point five" -> 2.5.
                    let said = ns.substring(with: m.range(at: 3)).lowercased()
                        .split(whereSeparator: { $0 == " " || $0 == "-" })
                    let digits = said.compactMap { ones.firstIndex(of: String($0)).flatMap { $0 < 10 ? String($0) : nil } }
                    guard digits.count == said.count else { continue }
                    number += "." + digits.joined()
                }
            }
            out.replaceCharacters(in: m.range, with: number + "%")
        }
        return ranges(out as String)
    }

    private static let range: NSRegularExpression = {
        let word = (ones + tens.filter { !$0.isEmpty } + ["hundred"]).joined(separator: "|")
        return try! NSRegularExpression(
            pattern: #"\b((?:"# + word + ")(?:[ -](?:" + word + #"))*)( (?:and|to|or) \d+(?:\.\d+)?%)"#,
            options: [.caseInsensitive])
    }()

    /// The first number of a percent range: "five and 10%" -> "5 and 10%".
    private static func ranges(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for m in range.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let n = value(ns.substring(with: m.range(at: 1))) else { continue }
            out.replaceCharacters(in: m.range(at: 1), with: String(n))
        }
        return out as String
    }

    /// A spelled number before a unit word, in digits: "five milliseconds" -> "5 milliseconds".
    private static let spelledUnit: NSRegularExpression = {
        let words = Set((spoken + rates).map(\.0)).sorted { $0.count > $1.count }.joined(separator: "|")
        return try! NSRegularExpression(pattern: #"\b("# + spelled + #")(?=[ -](?:"# + words + #")s?\b)"#,
                                        options: [.caseInsensitive])
    }()

    private static func spelledNumbers(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for m in spelledUnit.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            // "two Hertz offices": a capital makes it a name.
            let unit = ns.substring(from: m.range.location + m.range.length + 1)
            guard unit.first?.isLowercase == true, let n = value(ns.substring(with: m.range(at: 1))) else { continue }
            out.replaceCharacters(in: m.range(at: 1), with: String(n))
        }
        return out as String
    }

    static func apply(_ text: String) -> String {
        var out = spelledNumbers(percents(text))
        for (word, unit) in rates {
            out = out.replacingOccurrences(of: #"(?i)\b"# + number + #"[ -]"# + word + #"s? per second\b"#,
                                           with: "$1 " + unit, options: .regularExpression)
        }
        for (word, unit) in spoken {
            out = out.replacingOccurrences(of: #"(?i)\b"# + number + #"[ -]"# + word + #"s?\b"#,
                                           with: "$1 " + unit, options: .regularExpression)
        }
        let units = (spoken + rates).map(\.1).map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return out.replacingOccurrences(of: #"\b"# + number + "(" + units + #")(?![\w/])"#,
                                        with: "$1 $2", options: .regularExpression)
    }
}
