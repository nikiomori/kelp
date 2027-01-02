// The sidebar's list as it scrolls: on AppKit's own thread, with a swipe sideways to another profile kept from it, and
// without making a row again each time it comes back into view.
import AppKit
import Core
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A trackpad's scroll over the list: `phase` and `momentum` as Core Graphics numbers them (1 began, 2 changed, 4
/// ended, 128 fingers resting), or a mouse wheel's click when it isn't `precise`.
private func scrollEvent(_ dx: Int32, _ dy: Int32, phase: Int64, momentum: Int64 = 0, precise: Bool = true) throws
    -> NSEvent
{
    let cg = try #require(
        CGEvent(
            scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2, wheel1: dy, wheel2: dx,
            wheel3: 0))
    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: precise ? 1 : 0)
    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    return try #require(NSEvent(cgEvent: cg))
}

/// A two-finger swipe sideways across the list steps once per gesture, the other way for the other direction, and a
/// scroll up and down steps nowhere.
@MainActor @Test func aSwipeAcrossTheListStepsOncePerGesture() throws {
    let scroll = SidebarScrollView()
    var told: [Int] = []
    scroll.swiped = { told.append($0) }
    func gesture(_ dx: Int32, _ dy: Int32) throws {
        for (phase, step) in [(Int64(128), Int32(0)), (1, 1), (2, 1), (2, 1), (2, 1), (2, 1), (4, 0)] {
            _ = scroll.holds(try scrollEvent(dx * step, dy * step, phase: phase))
        }
    }
    try gesture(-30, 0)
    #expect(told.count == 1)
    try gesture(30, 0)
    #expect(told.count == 2 && told[1] == -told[0])
    try gesture(2, -30)
    #expect(told.count == 2)
}

/// None of a swipe reaches the list's scroll view, which would take the rest of the gesture from its first event on
/// AppKit's own thread, out of the swipe's sight. A scroll up and down, its coasting and a mouse wheel all reach it.
@MainActor @Test func aSwipeIsKeptFromTheListAndAScrollIsNot() throws {
    let scroll = SidebarScrollView()
    scroll.swiped = { _ in }
    let rows: [(name: String, events: [NSEvent], held: [Bool])] = try [
        (
            "swipe",
            [
                scrollEvent(0, 0, phase: 128), scrollEvent(-6, 1, phase: 1), scrollEvent(-6, 2, phase: 2),
                scrollEvent(-1, -9, phase: 2), scrollEvent(0, 0, phase: 4)
            ], [true, true, true, true, true]
        ),
        (
            "scroll",
            [
                scrollEvent(0, 0, phase: 128), scrollEvent(1, -6, phase: 1), scrollEvent(-9, -2, phase: 2),
                scrollEvent(0, 0, phase: 4)
            ], [true, false, false, false]
        ),
        (
            "coasting", [scrollEvent(-9, 0, phase: 0, momentum: 1), scrollEvent(-9, 0, phase: 0, momentum: 2)],
            [false, false]
        ),
        (
            "wheel", [scrollEvent(-1, 0, phase: 0, precise: false), scrollEvent(0, -1, phase: 0, precise: false)],
            [false, false]
        )
    ]
    for row in rows {
        #expect(row.events.map(scroll.holds) == row.held, "\(row.name)")
    }
}

/// The list scrolls on AppKit's own thread. A scroll view or list that overrides `scrollWheel` is scrolled event by
/// event on the main thread, and the list stuttered whenever the main thread was busy.
@MainActor @Test func theListScrollsOffTheMainThread() {
    #expect(SidebarScrollView.isCompatibleWithResponsiveScrolling)
    #expect(SidebarOutline.isCompatibleWithResponsiveScrolling)
}

/// A row scrolled out of the list and back has the cell it had, because making cells was most of what a scroll step
/// cost. The cell comes back as a new one would: not under the pointer, and its icon not glowing though it glowed
/// as it went.
extension OneAtATime {
    @Test func aRowScrolledBackKeepsItsCell() throws {
        let project = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-kept")
        let many = (1...40).map {
            Worktree(id: "w\($0)", repoId: "r1", branch: "feat/\($0)", path: "/tmp/kelp-kept/\($0)")
        }
        let (vc, o, window) = try makeSidebar(repos: [project], worktrees: many, sessions: [])
        window.orderFrontRegardless()   // only a list on screen drops rows (never seen: unseen.c)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 280, height: 600))   // on screen it took the list's smallest size
        vc.view.layoutSubtreeIfNeeded()
        let clip = try #require(o.enclosingScrollView?.contentView)
        #expect(o.frame.height > clip.bounds.height * 2)   // the first row can go wholly out of the list
        let first = try #require(o.view(atColumn: 0, row: 0, makeIfNecessary: false) as? SidebarCell)
        vc.app.arrangement.projectColors["r1"] = .blue   // only a coloured icon glows
        first.update()
        first.showHoverControls(true)
        vc.glowing = first.node.key
        #expect(first.slot.layer?.sublayers?.first?.shadowOpacity == 1)
        func scroll(to y: CGFloat) {
            clip.scroll(to: NSPoint(x: 0, y: y))
            o.enclosingScrollView?.reflectScrolledClipView(clip)
            o.layoutSubtreeIfNeeded()
        }
        scroll(to: o.frame.height - clip.bounds.height)
        #expect(o.view(atColumn: 0, row: 0, makeIfNecessary: false) == nil)   // its row went
        vc.glowing = nil
        scroll(to: 0)
        let back = try #require(o.view(atColumn: 0, row: 0, makeIfNecessary: false) as? SidebarCell)
        #expect(back === first)
        #expect(!back.hovering)
        #expect(back.slot.layer?.sublayers?.first?.shadowOpacity == 0)
    }
}
