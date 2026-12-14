import CoreGraphics
import Foundation

/// Two quick taps of the same Control key with nothing else in between: a
/// deliberate gesture, unlike a hand resting on Control, a Control+key
/// shortcut, Control+Space itself, or Control held to pick a delivery.
/// Fed every input event the hotkey tap sees, in order, on its thread.
struct ControlTaps: Equatable {
    enum Side: Equatable { case left, right }

    /// Longest a tap may be held down, in seconds.
    static let maxHold = 0.22
    /// From the first tap's release to the second press: shorter is key
    /// bounce, longer is two separate presses.
    static let gap = 0.03...0.32

    private var down: (side: Side, at: TimeInterval)?
    private var firstUp: (side: Side, at: TimeInterval)?
    /// The take the taps belong to: a tap in one recording never pairs with
    /// one in the next.
    private var take: Int?

    static func == (a: ControlTaps, b: ControlTaps) -> Bool {
        a.down?.side == b.down?.side && a.down?.at == b.down?.at
            && a.firstUp?.side == b.firstUp?.side && a.firstUp?.at == b.firstUp?.at && a.take == b.take
    }

    /// One Control key went down or up. `alone`: no other modifier is held
    /// (nor the other Control). Returns true on the release that completes
    /// the second tap, then starts over.
    mutating func control(_ side: Side, isDown: Bool, alone: Bool, at t: TimeInterval, take: Int) -> Bool {
        if self.take != take { self = ControlTaps(); self.take = take }
        guard alone else { return reset() }
        if isDown {
            guard down == nil else { return reset() }
            if let first = firstUp, first.side != side || !Self.gap.contains(t - first.at) { firstUp = nil }
            down = (side, t)
            return false
        }
        guard let press = down, press.side == side, t - press.at <= Self.maxHold, t >= press.at else { return reset() }
        down = nil
        if firstUp != nil {
            self = ControlTaps()
            self.take = take
            return true
        }
        firstUp = (side, t)
        return false
    }

    /// Any other input: a key (the hotkey and Escape too), a click, another
    /// modifier. Starts over.
    @discardableResult
    mutating func reset() -> Bool {
        down = nil
        firstUp = nil
        return false
    }

    /// Device-dependent flag bits for each Control key (IOLLEvent.h), so a
    /// press of one while the other is down is seen.
    static let leftBit: UInt64 = 0x0000_0001
    static let rightBit: UInt64 = 0x0000_2000

    /// Reads a Control key's flagsChanged: which side, whether it went down,
    /// and whether Control is the only modifier involved. Nil for other keys.
    static func read(keyCode: Int, flags: CGEventFlags) -> (side: Side, isDown: Bool, alone: Bool)? {
        let side: Side
        switch keyCode {
        case 59: side = .left   // kVK_Control
        case 62: side = .right  // kVK_RightControl
        default: return nil
        }
        let raw = flags.rawValue
        let left = raw & leftBit != 0, right = raw & rightBit != 0
        let isDown = side == .left ? left : right
        let others = flags.intersection([.maskShift, .maskAlternate, .maskCommand, .maskSecondaryFn])
        // Down: only this Control. Up: nothing left held.
        let alone = others.isEmpty && (isDown ? (left != right) : (!left && !right && !flags.contains(.maskControl)))
        return (side, isDown, alone)
    }
}
