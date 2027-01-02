import AppKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import BuiltinIssues
@testable import Core
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// What opens, closes or moves goes by where it is heading. What it reads is from the last time the screen drew, and
// behind a closed lid that is hours ago, while the agents go on.

/// A line sent back before the screen drew any of its way goes back, and one sent out again comes out.
@MainActor @Test func aLineSentBackAtOnceGoesBack() throws {
    _ = NSApplication.shared
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
    let host = try #require(window.contentView)
    let slot = NSView(), slotHeight = slot.heightAnchor.constraint(equalToConstant: 0), runs = CIHistoryStrip()
    slot.pinBottom(NSTextField(labelWithString: "Claude Code has this page"))
    slotHeight.isActive = true
    let history = CIRuns.History(runs: [], lastGreen: nil, greenInARow: 0)
    let lines: [(view: NSView, show: @MainActor (Bool) -> Void)] = [
        (slot, { slot.reveal(slotHeight, open: $0) }), (runs, { runs.show($0 ? history : nil) })
    ]
    for line in lines {
        host.addSubview(line.view)
        let height = try #require(line.view.constraints.first { $0.firstAttribute == .height && $0.secondItem == nil })
        for open in [true, false, true] {
            line.show(open)
            #expect((height.animator().constant > 0) == open, "\(type(of: line.view))")
        }
    }
}

/// The sidebar's toggle is beside the traffic lights again when a sidebar put away is brought back at once.
@MainActor @Test func theToggleComesBackWithTheSidebar() throws {
    _ = testHome
    _ = NSApplication.shared
    let main = MainWindowController(app: AppModel()), floor = try #require(main.toggleFloor)
    let beside = floor.animator().constant
    for away in [true, false] {
        main.setAutoHide(main.left, away)
        #expect((floor.animator().constant == beside) == !away)
    }
}
