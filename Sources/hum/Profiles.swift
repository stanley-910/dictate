import Foundation

extension Config {
    /// One app's overrides in `profiles`, keyed by its bundle ID. Every field
    /// is optional; a missing one keeps the global setting.
    struct Profile: Codable {
        /// Terms added to the global `dictionary`.
        var dictionary: [String]?
        /// Run after the global `replacements`.
        var replacements: [Replacement]?
        var casing: Casing?
        var endPeriod: Bool?
        var punctuation: Bool?
        var codeNotation: Bool?
        var codeSpans: Bool?
        var oxfordComma: Bool?
        var units: Bool?
        var layout: Bool?
        var quotes: Bool?
        var paths: Bool?
        var homophones: Bool?
        var trailingSpace: Bool?
        var cursorContext: Bool?
        /// false: a send delivery is a plain paste in this app, with no Return.
        var send: Bool?

        /// A profile that does not decode is logged and left out, so it
        /// never breaks the rest of the config.
        struct Lenient: Decodable {
            let profile: Profile?

            init(from decoder: Decoder) throws {
                do {
                    profile = try Profile(from: decoder)
                } catch {
                    let app = decoder.codingPath.last?.stringValue ?? "?"
                    log("config: profile \(app) skipped: \(Profile.describe(error))")
                    profile = nil
                }
            }
        }

        /// The profiles that decoded; none when `profiles` is not an object.
        static func table(_ decode: () throws -> [String: Lenient]?) -> [String: Profile] {
            do {
                return (try decode() ?? [:]).compactMapValues(\.profile)
            } catch {
                log("config: profiles skipped: \(describe(error))")
                return [:]
            }
        }

        /// The key path and reason, without the value.
        private static func describe(_ error: Error) -> String {
            guard let e = error as? DecodingError else { return "\(error)" }
            switch e {
            case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c):
                let at = c.codingPath.map(\.stringValue).joined(separator: ".")
                return at.isEmpty ? c.debugDescription : "\(at): \(c.debugDescription)"
            @unknown default:
                return "\(e)"
            }
        }
    }

    /// This config with `bundleID`'s profile laid over it; unchanged for nil
    /// or an app with no profile.
    func forApp(_ bundleID: String?) -> Config {
        guard let bundleID, let p = profiles[bundleID] else { return self }
        var c = self
        if let terms = p.dictionary {
            let known = Set(dictionary.map { $0.lowercased() })
            c.dictionary += terms.filter { !known.contains($0.lowercased()) }
        }
        if let more = p.replacements { c.replacements += more }
        if let v = p.casing { c.casing = v }
        if let v = p.endPeriod { c.endPeriod = v }
        if let v = p.punctuation { c.punctuation = v }
        if let v = p.codeNotation { c.codeNotation = v }
        if let v = p.codeSpans { c.codeSpans = v }
        if let v = p.oxfordComma { c.oxfordComma = v }
        if let v = p.units { c.units = v }
        if let v = p.layout { c.layout = v }
        if let v = p.quotes { c.quotes = v }
        if let v = p.paths { c.paths = v }
        if let v = p.homophones { c.homophones = v }
        if let v = p.trailingSpace { c.trailingSpace = v }
        if let v = p.cursorContext { c.cursorContext = v }
        return c
    }

    /// False when `bundleID`'s profile sets `send: false`.
    func allowsSend(for bundleID: String?) -> Bool {
        guard let bundleID else { return true }
        return profiles[bundleID]?.send ?? true
    }

    /// `delivery`, with a send made a plain paste where the app's profile forbids it.
    func delivery(_ delivery: Delivery, for bundleID: String?) -> Delivery {
        delivery == .send && !allowsSend(for: bundleID) ? .paste : delivery
    }

    /// `t` with its text rules run again under `bundleID`'s profile, keeping
    /// the recording, length and input. The same `t` when the app has none.
    func reprocess(_ t: Transcript, for bundleID: String?) -> Transcript {
        guard let bundleID, profiles[bundleID] != nil else { return t }
        var out = forApp(bundleID).transcript(t.raw)
        out.recording = t.recording
        out.seconds = t.seconds
        out.input = t.input
        out.cold = t.cold
        return out
    }
}
