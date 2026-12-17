import AppKit
import Testing
@testable import hum

/// The Settings number control: stepping between stops, and typing any value in range.
@MainActor struct StopFieldTests {
    let confirm = StopField.seconds([0, 5, 10, 15, 20, 30, 45, 60], zero: "Never")

    @Test func stepsToTheNextStop() {
        let stops = confirm.stops
        #expect(StopField.step(10, in: stops, up: true) == 15)
        #expect(StopField.step(10, in: stops, up: false) == 5)
        // From a typed value between stops, to the stop on that side.
        #expect(StopField.step(12, in: stops, up: true) == 15)
        #expect(StopField.step(12, in: stops, up: false) == 10)
        #expect(StopField.step(60, in: stops, up: true) == nil)
        #expect(StopField.step(0, in: stops, up: false) == nil)
    }

    @Test func typingLandsWhereTyped() {
        #expect(StopField.typed("12", in: confirm)! == (12, false))
        #expect(StopField.typed("12 s", in: confirm)! == (12, false))
        #expect(StopField.typed("90", in: confirm)! == (60, true))
        #expect(StopField.typed("-3", in: confirm)! == (0, true))
        #expect(StopField.typed("soon", in: confirm) == nil)
        let keep = StopField.Spec(stops: [0, 5, 10, 20, 50, 100], integer: true) { "\($0)" }
        #expect(StopField.typed("7.6", in: keep)! == (8, false))
    }

    @Test func formats() {
        #expect(confirm.format(0) == "Never")
        #expect(confirm.format(12) == "12 s")
        #expect(StopField.seconds([0.15, 0.6], digits: 2).format(0.4) == "0.40 s")
        #expect(StopField.seconds([0.25, 10]).format(1.5) == "1.5 s")
    }

    @Test func darkestDotIsTheNearestStop() {
        #expect(StopField.nearest(12, in: confirm.stops) == 2)
        #expect(StopField.nearest(13, in: confirm.stops) == 3)
        #expect(StopField.nearest(60, in: confirm.stops) == 7)
    }

    @Test func viewReportsEachChange() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let field = StopFieldView(frame: NSRect(x: 10, y: 10, width: StopFieldView.width, height: StopFieldView.height))
        window.contentView?.addSubview(field)
        var seen: [Double] = []
        field.spec = confirm
        field.value = 10
        field.onChange = { seen.append($0) }
        field.nudge(up: true)
        field.nudge(up: true)
        field.type("42")
        field.type("600")
        field.nudge(up: true)
        #expect(seen == [15, 20, 42, 60])
        #expect(field.value == 60)
    }

    /// A drag moves the value it shows on every stop, but reports it once, as it
    /// is let go of: a write per stop made dragging stutter. Back where it began, nothing.
    @Test func aDragReportsOnceAsItIsLetGo() {
        let field = StopFieldView(frame: NSRect(x: 0, y: 0, width: StopFieldView.width, height: StopFieldView.height))
        var seen: [Double] = [], commits = 0
        field.spec = confirm
        field.value = 10
        field.onChange = { seen.append($0) }
        field.onCommit = { commits += 1 }
        field.drag(stops: 3)
        #expect(seen == [30] && field.value == 30 && !field.moving)
        field.drag(stops: 0)
        field.drag(stops: 2)
        field.drag(stops: -2)
        #expect(seen == [30, 60, 30])
        // A live field reports each stop as it passes.
        field.live = true
        field.drag(stops: 2)
        #expect(seen == [30, 60, 30, 45, 60])
        #expect(commits == 5)
        // Taken out of its window mid-drag, it keeps what it moved to.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(field)
        field.live = false
        field.moveWithoutLettingGo(up: false)
        field.removeFromSuperview()
        #expect(seen.last == 45 && !field.moving)
    }
}
