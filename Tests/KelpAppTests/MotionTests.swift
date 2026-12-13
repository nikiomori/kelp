import AppKit
import TestSupport
import Testing

@testable import DesignKit

/// A press takes 4 pt off a long control and at most a tenth off a small one, or a bar under a terminal shrinks by 90 pt.
@MainActor @Test func aPressDipsByPointsNotByShare() {
    func taken(_ w: CGFloat, _ h: CGFloat = 24) -> CGFloat {
        (1 - Motion.pressDip(CGSize(width: w, height: h))) * max(w, h)
    }
    #expect(abs(taken(22, 22) - 2.2) < 0.01)
    #expect(abs(taken(180) - 4) < 0.01)
    #expect(abs(taken(900) - 4) < 0.01)
}

/// Rings and glows started at different moments still keep step: each starts on the clock's beat, already past.
@MainActor @Test func endlessMotionStartsOnTheBeat() {
    let start = Motion.beat(2.4)
    #expect(start <= CACurrentMediaTime())
    #expect(abs(remainder(start, 2.4)) < 0.001)   // rounding can leave it just under a multiple
}

/// A tree of one long row under another, for `anOutlinesColumnStaysThePanelsWidth`.
@MainActor
private final class LongRows: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? 1 : 1 }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        item == nil ? "run" as NSString : "job" as NSString
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item as? NSString == "run" }
    func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let cell = NSTableCellView()
        cell.pin(NSTextField(labelWithString: String(repeating: "a long title of a run ", count: 8)))
        return cell
    }
}

/// Opening a row doesn't widen the column to the row's words: its right-hand end went past the panel's edge.
@MainActor @Test func anOutlinesColumnStaysThePanelsWidth() {
    let outline = NSOutlineView(), rows = LongRows()
    let scroll = outline.plainList("rows")
    scroll.frame = NSRect(x: 0, y: 0, width: 240, height: 300)
    outline.dataSource = rows
    outline.delegate = rows
    outline.reloadData()
    outline.expandItem(nil, expandChildren: true)
    scroll.layoutSubtreeIfNeeded()
    #expect(outline.numberOfRows == 2)
    #expect(outline.frame.width <= 240)
}

/// A view in a window: only what's on screen moves. Motion as asked for, whatever the Mac running the tests asks, until
/// `offScreen`.
@MainActor func onScreen(_ view: NSView, in parent: NSView = NSView(), reduced: Bool = false) -> NSWindow {
    _ = NSApplication.shared
    Motion.pinned = reduced
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = parent
    parent.addSubview(view)
    view.frame = NSRect(x: 10, y: 10, width: 40, height: 16)
    return window
}

/// Done with `onScreen`'s window: motion is the Mac's to say again, for the tests that come after.
@MainActor func offScreen(_ window: NSWindow) {
    Motion.pinned = nil
    withExtendedLifetime(window) {}
}

/// A number that grew rolls up: the old one drifts up as it fades, the new one comes up from below.
@MainActor @Test func aGrowingNumberRollsUp() {
    let parent = NSView(), label = NSTextField(labelWithString: "3")
    let window = onScreen(label, in: parent)
    defer { offScreen(window) }
    label.roll(up: true)
    #expect(label.layer?.animation(forKey: "roll") != nil)
    let slide = label.layer?.animation(forKey: "slide") as? CABasicAnimation
    #expect(((slide?.fromValue as? NSValue)?.sizeValue.height ?? 0) < 0)   // from below: the window's y runs up
    let drift = parent.ghosts.first?.animation(forKey: "drift") as? CABasicAnimation
    #expect(((drift?.toValue as? NSNumber)?.doubleValue ?? 0) > 0)
    #expect(drift?.duration == Motion.fast)   // what leaves goes sooner
}

/// Under Reduce Motion a number changes in place: nothing rolls, no picture is left behind.
@MainActor @Test func aNumberDoesntRollUnderReduceMotion() {
    let parent = NSView(), label = NSTextField(labelWithString: "3")
    let window = onScreen(label, in: parent, reduced: true)
    defer { offScreen(window) }
    label.roll(up: true)
    #expect(label.layer?.animation(forKey: "roll") == nil)
    #expect(parent.subviews == [label])
}

/// An empty state fades as the list comes back rather than going at once, and one state crossfades into the next.
@MainActor @Test func anEmptyStateFadesOutAndIntoTheNext() {
    let empty = EmptyStateView()
    let window = onScreen(empty)
    defer { offScreen(window) }
    empty.show("No Changes")
    empty.show("Git Isn't Available")
    #expect(empty.layer?.animation(forKey: kCATransition) != nil)
    empty.show(nil)
    #expect(!empty.showing)
    #expect(!empty.isHidden)   // still there, fading
    empty.show("No Changes")   // back before it went
    #expect(empty.showing && !empty.isHidden && empty.alphaValue == 1)
}

/// The button under a long, wrapped line sits in the middle with the rest of the block, not at its left edge.
@MainActor @Test func anEmptyStatesButtonIsCentred() {
    let empty = EmptyStateView(), area = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 400))
    let window = onScreen(NSView(), in: area)
    defer { offScreen(window) }
    empty.place(in: area)
    area.layoutSubtreeIfNeeded()
    let button = NSButton(title: "Add Database…", target: nil, action: nil)
    empty.show(
        "No Databases", symbol: "cylinder",
        text:
            "Kelp looks in compose files, .env, config/database.yml, .idea and SQLite or DuckDB files of the project.",
        buttons: [button])
    area.layoutSubtreeIfNeeded()
    let frame = button.convert(button.bounds, to: empty)
    #expect(abs(frame.midX - empty.bounds.midX) < 1)
}

/// A closed tab's picture is gone in two thirds of the time its neighbours take to close over it. It is a layer over
/// the view, flipped parent or not, and no view: a view added and taken away for every change left AppKit's notes of
/// what it had worked out from its parent behind.
@MainActor @Test(arguments: [false, true]) func aGhostFadesOverWhatItIsGiven(flipped: Bool) async throws {
    let parent = flipped ? FlippedView() : NSView(), tab = NSView()
    tab.wantsLayer = true
    let window = onScreen(tab, in: parent)
    defer { offScreen(window) }
    parent.wantsLayer = true
    tab.leaveGhost(in: parent, duration: Motion.fast)
    let ghost = try #require(parent.ghosts.first)
    #expect(ghost.animation(forKey: "opacity")?.duration == Motion.fast)
    let tabLayer = try #require(tab.layer), host = try #require(parent.layer)
    #expect(tabLayer.convert(tabLayer.bounds, to: host) == ghost.frame)
    #expect(parent.subviews == [tab])
    #expect(try await waitFor(5) { ghost.superlayer == nil })
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A bar that comes or goes fades as it does; asked for the state it is already in, it stays as it is, unfaded.
@MainActor @Test(arguments: [(false, true, true), (true, false, true), (true, true, false), (false, false, false)])
func aBarFadesOnlyWhenItComesOrGoes(wasHidden: Bool, hidden: Bool, fades: Bool) {
    let bar = NSView()
    bar.isHidden = wasHidden
    let window = onScreen(bar)
    defer { offScreen(window) }
    bar.slide(hidden: hidden)
    #expect(bar.isHidden == hidden)
    #expect((bar.layer?.animation(forKey: kCATransition) != nil) == fades)
}

extension OneAtATime {
    /// What a wait shows stays up for a moment (`held`, shortened here), so an answer right behind it doesn't make it
    /// blink. A wait that showed nothing holds no answer up.
    @Test func aShownWaitStaysUpForAMoment() async {
        LoadingView.held = 0.1
        defer { LoadingView.held = 0.4 }
        let wait = LoadingView()
        let window = onScreen(wait)
        defer { offScreen(window) }
        var asked = Date.now
        await wait.settled()
        #expect(Date.now.timeIntervalSince(asked) < LoadingView.held / 2)
        asked = .now   // before it shows, so all of `held` is after it
        wait.show("Reading the list…")
        await wait.settled()
        #expect(Date.now.timeIntervalSince(asked) >= LoadingView.held - 0.01)
    }

    /// A wait for a first answer says nothing at first, so a quick answer changes nothing on screen, and shows once the
    /// wait has lasted. The answer ends the wait, whether or not it had shown: one answered at once never shows, not even
    /// by the time a wait started after it does.
    @Test func aWaitForAFirstAnswerShowsOnceItIsSlow() async throws {
        LoadingView.patience = 0.05
        defer { LoadingView.patience = 1 }
        let answered = LoadingView(rows: true), slow = LoadingView(rows: true)
        answered.wait("Reading the changes…")
        #expect(!answered.showing)
        answered.show(nil)   // the answer came within the second
        slow.wait("Reading the changes…")
        #expect(try await waitFor(10) { slow.showing })
        #expect(!answered.showing)
        slow.show(nil)
        #expect(!slow.showing)
    }
}

/// A list of names, for a table in a test.
@MainActor private final class Names: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var names: [String] = []
    func numberOfRows(in tableView: NSTableView) -> Int { names.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: names[row])
    }
}

extension OneAtATime {
    /// A refresh that changes a few rows of a list shows them moving: the row that goes leaves a picture that fades where
    /// it stood, a row that stays travels from where it stood, and the new one fades in. A refresh that changes many is
    /// the list changing as a whole, which just shows; so does any refresh without motion.
    @Test func aFewChangedRowsMoveAndManyJustShow() {
        _ = NSApplication.shared
        for reduced in [false, true] {
            Motion.pinned = reduced
            defer { Motion.pinned = nil }
            let list = Names(), table = NSTableView()
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
            table.addTableColumn(NSTableColumn())
            table.dataSource = list
            table.delegate = list
            scroll.documentView = table
            let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = scroll
            window.orderFrontRegardless()   // rows move only in a list that is on screen
            defer { window.orderOut(nil) }   // not closed: a window made in code releases itself when it closes
            func key(_ row: Int) -> String? { list.names.indices.contains(row) ? list.names[row] : nil }
            func refresh(_ names: [String]) {
                let places = table.rowPlaces(key), old = Set(list.names), now = Set(names)
                list.names = names
                table.reloadSettling(from: places, came: now.subtracting(old), gone: old.subtracting(now), key) {
                    table.reloadData()
                }
            }
            func moves(_ name: String) -> [String] {
                let row = list.names.firstIndex(of: name).flatMap { table.rowView(atRow: $0, makeIfNecessary: false) }
                return ["arrive", "slide"].filter { row?.layer?.animation(forKey: $0) != nil }
            }
            func pictures() -> Int { scroll.ghosts.count }
            refresh(["a", "b", "c"])   // the first rows have nowhere to come from
            table.layoutSubtreeIfNeeded()
            #expect(moves("a") == [] && pictures() == 0)
            refresh(["new", "a", "c"])
            #expect(moves("new") == (reduced ? [] : ["arrive"]) && moves("a") == (reduced ? [] : ["slide"]))
            #expect(moves("c") == [] && pictures() == (reduced ? 0 : 1))   // it stands where it stood; "b" left its picture
            refresh(["p", "q", "r", "s", "a"])
            #expect(moves("p") == [] && moves("a") == [] && pictures() == (reduced ? 0 : 1))
        }
    }
}

/// A copy lights what was copied once, in the pressed fill, and the light goes out by itself; clicks go through it.
/// Under Reduce Motion nothing lights.
@MainActor @Test(arguments: [false, true]) func aCopyLightsUpOnce(reduced: Bool) async throws {
    let view = NSView()
    let window = onScreen(view, reduced: reduced)
    defer { offScreen(window) }
    let rect = NSRect(x: 2, y: 3, width: 20, height: 8)
    view.flash([rect])
    #expect(view.subviews.count == (reduced ? 0 : 1))
    guard let light = view.subviews.first else { return }
    let part = light.layer?.sublayers?.first
    var pressed: CGColor?
    view.effectiveAppearance.performAsCurrentDrawingAppearance { pressed = NSColor.fillPressed.cgColor }
    #expect(light.layer?.sublayers?.count == 1 && part?.frame == rect && part?.backgroundColor == pressed)
    #expect(light.hitTest(NSPoint(x: 5, y: 5)) == nil)
    #expect(try await waitFor { view.subviews.isEmpty })   // the light went out by itself
}

/// Kelp waits with the arc an agent turns while it works: at the agent's speed and on the beat, so every busy thing
/// turns in step. Under Reduce Motion it stands still; stopped, it shows still unless told not to.
@MainActor
@Test(
    arguments: [
        (false, true, false, true, true),
        (true, true, false, true, false),
        (false, false, true, true, false),
        (false, false, false, false, false)
    ] as [(Bool, Bool, Bool, Bool, Bool)])
func kelpWaitsWithTheAgentsArc(_ row: (Bool, Bool, Bool, Bool, Bool)) {
    let (reduced, started, displayedWhenStopped, shows, turns) = row
    Motion.pinned = reduced
    defer { Motion.pinned = nil }
    let spinner = Spinner.small()
    spinner.isDisplayedWhenStopped = displayedWhenStopped
    if started { spinner.startAnimation(nil) }
    #expect(spinner.ring.isHidden == !shows)
    #expect(spinner.ring.strokeEnd == 0.75 && spinner.intrinsicContentSize.width == Metrics.iconSlot)
    let spin = spinner.ring.animation(forKey: "spin")
    #expect((spin != nil) == turns)
    if let spin {
        #expect(spin.duration == Motion.spin)
        #expect(spin.beginTime > 0 && abs(remainder(spin.beginTime, Motion.spin)) < 0.001)   // on the beat
    }
    spinner.stopAnimation(nil)
    #expect(spinner.ring.animation(forKey: "spin") == nil)
}

/// A list still loading has the light of a working chat's name passing over it, on the beat.
@MainActor @Test func aLoadingListHasAWorkingNamesLight() throws {
    Motion.pinned = false
    defer { Motion.pinned = nil }
    let rows = try #require(LoadingView(rows: true).skeleton)
    rows.shimmer(true)
    let sweep = try #require(rows.light.animation(forKey: "shimmer"))
    #expect(sweep.duration == Motion.shimmer)
    #expect(sweep.beginTime > 0 && abs(remainder(sweep.beginTime, Motion.shimmer)) < 0.001)
}
