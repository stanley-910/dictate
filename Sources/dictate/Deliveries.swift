import CoreGraphics
import Foundation

/// Transcripts waiting to be delivered, handed out in the order their
/// recordings stopped. A new recording can start while earlier ones are still
/// decoding; each result is held until every earlier one has been delivered,
/// so text never lands out of order.
struct DeliveryQueue<Job, Output> {
    private var nextTicket = 0
    private var nextOut = 0
    private var jobs: [Int: Job] = [:]
    private var done: [Int: Output] = [:]

    /// Recordings stopped and not yet delivered.
    var pending: Int { nextTicket - nextOut }
    var isEmpty: Bool { pending == 0 }
    /// The oldest job not yet handed out: the one whose text lands next.
    var first: Job? { jobs[nextOut] }

    /// Queues `job`; pass the ticket back to `finish` with its result.
    mutating func add(_ job: Job) -> Int {
        jobs[nextTicket] = job
        nextTicket += 1
        return nextTicket - 1
    }

    /// Records `ticket`'s result; returns every job now ready, oldest first
    /// (none while an earlier one is still decoding).
    mutating func finish(_ ticket: Int, _ output: Output) -> [(Job, Output)] {
        guard ticket >= nextOut, ticket < nextTicket, done[ticket] == nil else { return [] }
        done[ticket] = output
        var ready: [(Job, Output)] = []
        while let output = done.removeValue(forKey: nextOut), let job = jobs.removeValue(forKey: nextOut) {
            ready.append((job, output))
            nextOut += 1
        }
        return ready
    }
}

/// Where a transcript goes when it is ready.
enum PasteTarget {
    /// Terminal apps, by bundle identifier.
    static let terminals: Set<String> = [
        "com.mitchellh.ghostty", "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty",
    ]

    /// `chosen` (from the modifiers held), unless the app that was frontmost
    /// when the recording stopped is no longer frontmost: then a paste (or a
    /// send) would land in the wrong app, so it is copied instead. The pill is
    /// a non-activating panel and never becomes frontmost. When either app is
    /// unknown it is delivered as chosen.
    static func delivery(_ chosen: Config.Delivery, stoppedIn: pid_t?, frontNow: pid_t?) -> Config.Delivery {
        guard chosen != .copy, let stoppedIn, let frontNow, stoppedIn != frontNow else { return chosen }
        return .copy
    }
}

/// Which delivery modifiers count when a transcript lands. A modifier that is
/// part of the stop key itself ("control" with control+space) is always down
/// at the stop, so it says nothing then: it counts only if it is still held
/// `ownGraceSeconds` after the stop and when the text lands.
enum HeldModifiers {
    static let ownGraceSeconds: TimeInterval = 0.4

    /// The flags that pick the delivery. `nextRecording`: another recording
    /// is running, whose modifiers are its own, so only the stop's count.
    static func forDelivery(stop: CGEventFlags, now: CGEventFlags, own: CGEventFlags,
                            nextRecording: Bool) -> CGEventFlags {
        let stop = stop.subtracting(own)
        return nextRecording ? stop : stop.union(now)
    }

    /// The flags that already count toward the delivery of a dictation still
    /// decoding: as `forDelivery`, but the stop key's own modifier counts
    /// only once it has been held past the grace. Before that it may just be
    /// the hand on its way off the key.
    static func decided(stop: CGEventFlags, now: CGEventFlags, own: CGEventFlags, sinceStop: TimeInterval,
                        grace: TimeInterval = ownGraceSeconds) -> CGEventFlags {
        stop.subtracting(own).union(sinceStop < grace ? now.subtracting(own) : now)
    }

    /// Seconds to hold the delivery so a stop key's own modifier, still down,
    /// is not just the hand on its way off it; nil to deliver now.
    static func wait(own: CGEventFlags, now: CGEventFlags, sinceStop: TimeInterval,
                     grace: TimeInterval = ownGraceSeconds) -> TimeInterval? {
        guard !own.intersection(now).isEmpty, sinceStop < grace else { return nil }
        return grace - sinceStop
    }
}

/// A dictation decoded while the stop key's own modifier is still down and
/// that modifier alone decides between a paste and a send: the text is
/// pasted at once and only the Return waits. It is pressed once the grace
/// is over with the modifier still held, and never sooner than
/// `returnDelay` after the paste so the paste lands first. Letting go
/// before the grace, typing or clicking, a new recording or another app
/// coming to the front settles it as a paste. Times are seconds on one clock.
struct SendGate: Equatable {
    /// Why a send became a paste.
    enum Withdrawn: String, Equatable { case released, input, recording, focus }
    enum Step: Equatable {
        /// Nothing to do until then (or until the paste, when nil).
        case wait(until: TimeInterval?)
        /// Settled: no Return.
        case paste(Withdrawn)
        /// Press Return now.
        case send
    }

    static let returnDelay = 0.12

    /// When the grace after the stop key ends.
    let graceEnd: TimeInterval
    private(set) var pastedAt: TimeInterval?
    private(set) var withdrawn: Withdrawn?

    init(stoppedAt: TimeInterval, grace: TimeInterval) {
        graceEnd = stoppedAt + grace
    }

    mutating func pasted(at t: TimeInterval) {
        if pastedAt == nil { pastedAt = t }
    }

    /// The first reason sticks.
    mutating func withdraw(_ why: Withdrawn) {
        if withdrawn == nil { withdrawn = why }
    }

    /// The own modifier was let go at `t` (when the key event arrived, which
    /// main may handle later): before the grace ends, no send.
    mutating func released(at t: TimeInterval) {
        if t < graceEnd { withdraw(.released) }
    }

    /// What to do at `now`, with the own modifier `held` or not. A release
    /// before the grace ends settles it; after the grace it no longer can.
    mutating func step(now: TimeInterval, held: Bool) -> Step {
        if let withdrawn { return .paste(withdrawn) }
        if !held && now < graceEnd {
            withdraw(.released)
            return .paste(.released)
        }
        guard let pastedAt else { return .wait(until: nil) }
        let at = max(graceEnd, pastedAt + Self.returnDelay)
        if now < at { return .wait(until: at) }
        // Past the grace the modifier was held through it: the send stands.
        return .send
    }

    /// Whether the two outcomes the own modifier picks between are a paste
    /// (let go) and a send (held), the only case worth pasting early.
    static func decides(without: Config.Delivery, with: Config.Delivery) -> Bool {
        without == .paste && with == .send
    }

    /// Whether to paste a dictation before its own modifier has decided:
    /// plain text with no clipboard copies to fill in, into the app it was
    /// recorded for (still frontmost), with nothing else pasting and no new
    /// recording, and the own modifier the only difference between a paste
    /// and a send. Anything else waits out the grace as before.
    static func canPasteEarly(text: String, recording: Bool, pasterIdle: Bool, stoppedIn: pid_t?, frontNow: pid_t?,
                              without: Config.Delivery, with: Config.Delivery) -> Bool {
        guard !recording, pasterIdle, !text.isEmpty, !text.contains(ClipboardHistory.placeholder),
              let stoppedIn, stoppedIn == frontNow else { return false }
        return decides(without: without, with: with)
    }
}
