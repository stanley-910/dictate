import Foundation

/// Spoken paths written as paths: "home slash developer slash side slash
/// obsidian dash plugins" -> "~/Developer/side/obsidian-plugins", "slash etc
/// slash hosts" -> "/etc/hosts", "dot slash build" -> "./build", "config dot
/// json" inside a path -> "config.json". A path from home or the root is
/// looked up on disk, so each folder gets the spelling it really has
/// ("developer" -> "Developer", "obsidian plugins" -> "obsidian-plugins");
/// what is not there is written as spoken, in lowercase. "forward slash"
/// is "slash" between two words: "read forward slash write" -> "read/write". "the slash
/// command" and "a forward slash" stay prose; "and slash or" is "and/or".
enum Paths {
    /// The names in a folder, or nil when it cannot be read.
    typealias Lister = (String) -> [String]?

    static let disk: Lister = { try? FileManager.default.contentsOfDirectory(atPath: $0) }

    /// Before "slash", these mean the word itself is being talked about.
    private static let notBefore: Set<String> = [
        "a", "an", "the", "forward", "back", "backward", "trailing", "leading", "this", "that", "one", "each",
        "every", "no", "with", "use", "uses", "type", "add", "press", "of", "extra", "single", "double", "missing",
        "another", "final", "first", "last", "to", "is", "in",
        // The verb: "we should slash spending", "they slash prices".
        "should", "would", "could", "can", "will", "must", "might", "may", "shall", "did", "didn't",
        "don't", "won't", "can't", "i", "we", "you", "they", "he", "she",
    ]
    /// After "slash", these mean the same.
    private static let notAfter: Set<String> = [
        "command", "commands", "and", "or", "is", "in", "at", "key", "character", "symbol", "to", "after", "before",
        "here", "there", "then", "but", "the", "a", "an", "it", "them", "that", "this", "for", "on", "of", "as",
        "prices", "costs", "through", "sign", "mark", "with", "backslash",
    ]
    private static let joiners = ["dash": "-", "hyphen": "-", "underscore": "_", "dot": "."]

    private struct Token {
        var lead: String
        var core: String
        var trail: String
        var word: String { core.lowercased() }
        /// Something a path part can be made of.
        var plain: Bool {
            !core.isEmpty && core.allSatisfy { $0.isLetter || $0.isNumber || "_-.".contains($0) }
        }
    }

    /// One part of a path between slashes: its words, and what joins each to the next.
    private struct Part {
        var words: [String]
        var joins: [String] = []
        var spoken: String {
            var out = words[0]
            for (i, w) in words.dropFirst().enumerated() { out += (i < joins.count ? joins[i] : " ") + w }
            return out
        }
        var key: String { Paths.key(words.joined()) }
        /// A part said "dot files" may be the name "dotfiles".
        var dotted = false
    }

    private static func key(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func apply(_ text: String, home: String = NSHomeDirectory(), list: Lister = disk) -> String {
        guard text.range(of: "slash", options: .caseInsensitive) != nil else { return text }
        // The model sometimes writes the mark and the word: "creative/slash
        // productive", "creative slash/ productive" -> "creative/productive".
        let text = text.replacingOccurrences(
            of: #"(?i)(?<=[\p{L}\p{N}])(?: ?/ ?slash\b ?| slash ?/ ?)(?=[\p{L}\p{N}.~])"#, with: "/",
            options: .regularExpression)
        // Lines are kept apart; words within one are joined by single spaces.
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line(String($0), home: home, list: list) }.joined(separator: "\n")
    }

    private static func tokens(_ line: String) -> [Token] {
        line.split(separator: " ").map { raw in
            var s = raw[...]
            var lead = "", trail = ""
            while let c = s.first, !(c.isLetter || c.isNumber || "_.~".contains(c)) { lead.append(c); s = s.dropFirst() }
            while let c = s.last, !(c.isLetter || c.isNumber || c == "_") { trail.insert(c, at: trail.startIndex); s = s.dropLast() }
            return Token(lead: lead, core: String(s), trail: trail)
        }
    }

    private static func line(_ line: String, home: String, list: Lister) -> String {
        var t = tokens(line)
        // "read forward slash write": "forward slash" is the separator,
        // between two words; "a forward slash" stays the noun.
        var k = 1
        while k + 2 < t.count {
            // Only where a path follows: not "put forward slash before", "moved forward slash backward".
            if t[k].word == "forward", t[k].lead.isEmpty, t[k].trail.isEmpty, t[k + 1].word == "slash",
               t[k + 1].trail.isEmpty, t[k + 2].lead.isEmpty, t[k + 2].plain, !notAfter.contains(t[k + 2].word),
               t[k - 1].trail.isEmpty, t[k - 1].plain, !notBefore.contains(t[k - 1].word),
               !t[k - 1].word.hasSuffix("ed") {
                t.remove(at: k)
            }
            k += 1
        }
        guard t.contains(where: { $0.word == "slash" }) else { return line }
        var out: [String] = []
        var i = 0
        while i < t.count {
            if let (path, next, lead, trail) = path(t, at: i, home: home, list: list) {
                out.append(lead + path + trail)
                i = next
            } else {
                out.append(t[i].lead + t[i].core + t[i].trail)
                i += 1
            }
        }
        return out.joined(separator: " ")
    }

    private static func isSlash(_ t: [Token], _ i: Int) -> Bool {
        i < t.count && t[i].word == "slash" && t[i].lead.isEmpty
    }

    /// A word, then any "dash word", "dot word" after it. Stops at a word
    /// with punctuation after it.
    private static func joined(_ t: [Token], from i: Int) -> (Part, Int)? {
        guard i < t.count, t[i].plain, t[i].word != "slash" else { return nil }
        var part = Part(words: [t[i].core])
        var j = i
        // "dot config": a hidden name.
        if t[i].word == "dot" {
            guard t[i].trail.isEmpty, i + 1 < t.count, t[i + 1].plain, t[i + 1].lead.isEmpty,
                  t[i + 1].word != "slash", joiners[t[i + 1].word] == nil else { return nil }
            part = Part(words: ["." + t[i + 1].core])
            part.dotted = true
            j = i + 1
        } else if joiners[t[i].word] != nil {
            return nil
        }
        while t[j].trail.isEmpty, j + 2 < t.count, let join = joiners[t[j + 1].word], t[j + 1].trail.isEmpty,
              t[j + 1].lead.isEmpty, t[j + 2].plain, t[j + 2].lead.isEmpty, t[j + 2].word != "slash",
              joiners[t[j + 2].word] == nil {
            part.joins.append(join)
            part.words.append(t[j + 2].core)
            j += 2
        }
        return (part, j)
    }

    /// The path starting at token `i`: its text, the token after it, and
    /// the punctuation around it.
    private static func path(_ t: [Token], at i: Int, home: String, list: Lister) -> (String, Int, String, String)? {
        var root: String?  // "~", "", ".", ".."
        var parts: [Part] = []
        var j = i  // the token the next "slash" should follow
        let lead = t[i].lead

        if isSlash(t, i) {
            // "slash etc slash hosts": the root, when a second slash follows.
            root = ""
            j = i - 1
        } else if t[i].word == "dot", t[i].trail.isEmpty, isSlash(t, i + 1) {
            root = "."
        } else if t[i].word == "dot", t[i].trail.isEmpty, i + 2 < t.count, t[i + 1].word == "dot",
                  t[i + 1].trail.isEmpty, t[i + 1].lead.isEmpty, isSlash(t, i + 2) {
            root = ".."
            j = i + 1
        } else if ["home", "tilde", "~"].contains(t[i].word), t[i].trail.isEmpty, isSlash(t, i + 1) {
            root = "~"
        } else {
            guard let (part, end) = joined(t, from: i), !part.dotted, t[end].trail.isEmpty, isSlash(t, end + 1),
                  !notBefore.contains(part.words[0].lowercased()) || part.words.count > 1 else { return nil }
            // "edit slash etc slash hosts": the word before is not a folder
            // when what follows is a path from the root.
            if part.words.count == 1, let (next, after) = joined(t, from: end + 2), isSlash(t, after + 1),
               let names = list("/"), match(next, in: names) != nil { return nil }
            parts = [part]
            j = end
        }

        // Each "slash" and the part after it.
        var last = j
        var dir: String? = root == "~" ? home : root == "" ? "/" : nil
        var written: [String] = parts.map { tidy($0.spoken) }
        while isSlash(t, j + 1), t[j + 1].trail.isEmpty, j + 2 < t.count, t[j + 2].lead.isEmpty,
              !notAfter.contains(t[j + 2].word) || isSlash(t, j + 3)
                || (j >= 0 && t[j].word == "and" && t[j + 2].word == "or") {
            guard var (part, end) = joined(t, from: j + 2) else { break }
            // Unjoined words up to the next slash belong to this part too:
            // "slash my notes slash".
            if part.words.count == 1, !part.dotted, t[end].trail.isEmpty {
                var k = end + 1
                while k < t.count, k <= end + 2, t[k].plain, t[k].lead.isEmpty, t[k].trail.isEmpty, !isSlash(t, k) { k += 1 }
                // Only a name that is there: "hosts and slash usr" is two paths.
                let long = Part(words: t[(j + 2)..<max(k, j + 3)].map(\.core), joins: Array(repeating: " ", count: max(k, j + 3) - j - 3))
                if k > end + 1, isSlash(t, k), let d = dir, let names = list(d), match(long, in: names) != nil {
                    part = long
                    end = k - 1
                }
            }
            // On disk the name may run on past the first word: "obsidian
            // plugins" for obsidian-plugins.
            if let d = dir, let names = list(d) {
                var found: String?
                if part.joins.allSatisfy({ $0 == " " }) || part.joins.isEmpty, !isSlash(t, end + 1) {
                    for extra in stride(from: 2, through: 1, by: -1) where found == nil {
                        let stop = end + extra
                        guard part.words.count == 1, !part.dotted, stop < t.count,
                              t[(end + 1)...stop].allSatisfy({ $0.plain && $0.lead.isEmpty && $0.word != "slash" }),
                              t[end..<stop].allSatisfy({ $0.trail.isEmpty }) else { continue }
                        let long = key(t[(j + 2)...stop].map(\.core).joined())
                        if let name = names.first(where: { key($0) == long }) { found = name; end = stop }
                    }
                }
                found = found ?? match(part, in: names)
                if let found {
                    written.append(found)
                    dir = (d as NSString).appendingPathComponent(found)
                } else {
                    written.append(tidy(part.spoken))
                    dir = nil
                }
            } else {
                written.append(tidy(part.spoken))
                dir = nil
            }
            parts.append(part)
            j = end
            last = end
            if !t[end].trail.isEmpty { break }
        }

        let slashes = written.count - (root == nil ? 1 : 0)
        guard slashes >= 1, last < t.count, last >= i else { return nil }
        // A lone "slash word" is not a path from the root.
        if root == "", written.count < 2 { return nil }
        let text = (root.map { $0 + "/" } ?? "") + written.joined(separator: "/")
        return (text, last + 1, lead, t[last].trail)
    }

    /// The name in `names` this part means: the same letters and digits,
    /// whatever the case and the marks between them.
    private static func match(_ part: Part, in names: [String]) -> String? {
        let spoken = part.spoken.lowercased()
        return names.first { $0.lowercased() == spoken } ?? names.first { key($0) == part.key }
            ?? (part.dotted ? names.first { key($0) == "dot" + part.key } : nil)
    }

    /// A part that is not on disk: the model's capital on a plain word
    /// ("Obsidian") is its guess at a name, not the folder's spelling.
    private static func tidy(_ s: String) -> String {
        let letters = s.filter(\.isLetter)
        guard let first = letters.first, first.isUppercase, letters.dropFirst().allSatisfy(\.isLowercase) else { return s }
        return s.lowercased()
    }
}
