import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinActivity
@testable import BuiltinDatabases
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@testable import KelpApp
@testable import KelpKit

// The window's small parts as they stand: the title bar, the tab strip, the inspector's icons and its panels' bars and
// empty states.

/// Every view of type `T` in `view`, itself included.
@MainActor private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
}

/// `vc` in a window that's never shown.
@MainActor private func window(for vc: NSViewController, _ size: NSSize = NSSize(width: 320, height: 500)) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentViewController = vc
    vc.view.frame = NSRect(origin: .zero, size: size)
    vc.view.layoutSubtreeIfNeeded()
    return window
}

/// The » opens its menu on a pointer that rests as long as a hover card waits, not one passing over on its way.
@MainActor @Test func theMoreIconOpensOnlyOnAPointerThatRests() async throws {
    let icon = PanelIcon("chevron.right.2", "More")
    var opened = false
    icon.rested = { opened = true }
    let enter = try #require(
        NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
    let entered = Date()
    icon.mouseEntered(with: enter)
    #expect(try await waitFor { opened })
    #expect(Date().timeIntervalSince(entered) >= Motion.hoverOpen)   // not a slide's time
}

/// The Issues panel switches between pull requests and issues, pull requests first, with no filter menu; a tracker
/// joins them only once connected.
@MainActor @Test func theIssuesPanelSwitchesBetweenPullRequestsAndIssues() {
    let app = AppModel(builtins: [])
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    _ = panel.view
    #expect((0..<panel.source.segmentCount).map { panel.source.label(forSegment: $0) } == ["Pull Requests", "Issues"])
    #expect(panel.shown == .pulls && panel.filter.isHidden)
    // ⋯ opens the list's own page on the site, and says where to connect a tracker while one isn't.
    #expect(
        panel.moreMenu().items.map(\.title) == [
            "Refresh", "", "Open Pull Requests on GitHub", "Connect Linear or Jira…"
        ])
    panel.source.selectedSegment = 1
    #expect(panel.shown == .issues)
    panel.trackerMissing = false
    #expect(panel.moreMenu().items.map(\.title) == ["Refresh", "", "Open Issues on GitHub"])
    panel.setSources([.pulls, .issues, .linear])
    #expect(panel.shown == .issues && panel.source.segmentCount == 3)
}

/// The switch is as wide as its words at the panel's left, and with both trackers connected its four lists still fit
/// the narrowest panel beside ⋯.
@MainActor @Test(arguments: [(400, 2), (260, 4)] as [(CGFloat, Int)])
func theIssuesSwitchHugsItsWordsAndFits(width: CGFloat, lists: Int) {
    let app = AppModel(builtins: [])
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled], backing: .buffered,
        defer: true)
    window.contentView?.addSubview(panel.view)   // not shown
    panel.view.frame = NSRect(x: 0, y: 0, width: width, height: 400)
    panel.source.isHidden = false   // as with a project open
    panel.setSources(Array([.pulls, .issues, .linear, .jira].prefix(lists)))
    panel.view.layoutSubtreeIfNeeded()
    let shown = panel.source.convert(panel.source.bounds, to: panel.view)
    #expect(shown.minX == Metrics.inset || shown.minX == Metrics.insetTrailing, "\(shown)")
    #expect(shown.maxX <= width - 2 * Metrics.inset, "\(shown)")
    if lists == 2 { #expect(shown.width < width * 0.6, "\(shown)") }
}

/// The new-agent button's logo rests grey at a secondary mark's strength: at least 3:1 on the strip, not faded twice
/// until it nearly vanished.
@MainActor @Test func theNewAgentLogoRestsAtAMarksStrength() throws {
    let orange = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1).setFill()
        rect.fill()
        return true
    }
    let strip = TabStrip()
    strip.setNewAgent(icon: orange, grey: orange.grayscale, name: "Claude Code")
    let button = try #require(
        views(CapsuleSegment.self, in: strip).first { $0.accessibilityLabel() == "New Claude Code" })
    let rest = try #require(button.image)
    let canvas = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 16, height: 16).fill()
    rest.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
    NSGraphicsContext.restoreGraphicsState()
    let ink = try #require(canvas.colorAt(x: 8, y: 8)?.usingColorSpace(.sRGB))
    func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    let lum =
        0.2126 * linear(ink.redComponent) + 0.7152 * linear(ink.greenComponent) + 0.0722 * linear(ink.blueComponent)
    #expect((1 + 0.05) / (lum + 0.05) >= 3, "\(ink)")
}

/// The line over Graph draws whole, as thick as the line over the changes: the bar doesn't cut off the part of it
/// NSBox draws over its frame.
@MainActor @Test func theLineOverGraphIsWhole() throws {
    let bar = GraphBar()
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
    root.addSubview(bar)
    bar.frame = NSRect(x: 0, y: 100.25, width: 200, height: GraphBar.height)
    bar.layoutSubtreeIfNeeded()
    let line = try #require(views(NSBox.self, in: bar).first { $0.boxType == .separator })
    #expect(line.visibleRect.contains(line.bounds), "\(line.visibleRect) of \(line.bounds)")
}

/// The file tab's Edit / Split / Preview capsule sits centred in the bar's room under its line, clear of it.
@MainActor @Test func theStatusBarsCapsuleClearsItsLine() throws {
    let bar = EditorStatusBar(url: URL(fileURLWithPath: "/tmp/a.md"), language: "markdown")
    let modes = CapsuleSegments(labels: ["Edit", "Split", "Preview"], name: "Mode")
    bar.show(modes: modes)
    bar.frame = NSRect(x: 0, y: 0, width: 600, height: bar.fittingSize.height)
    bar.layoutSubtreeIfNeeded()
    let at = bar.convert(modes.bounds, from: modes)
    let above = bar.bounds.maxY - Metrics.hairline - at.maxY, below = at.minY - bar.bounds.minY
    #expect(abs(above - below) <= 1 && above >= 1, "\(at) in \(bar.bounds)")   // within a pixel at 1x
}

/// "# Pull Requests" is among Quick Open's keys only while Issues gives "#" its list.
@MainActor @Test(arguments: [(issues: false, shown: false), (issues: true, shown: true)])
func quickOpenNamesHashOnlyWhenItWorks(issues: Bool, shown: Bool) {
    let app = AppModel(builtins: issues ? [Builtins.issues] : [])
    app.extensions.reload()
    let open = QuickOpen(app: app)
    open.build()
    open.list(query: "")
    #expect(open.keys.stringValue.contains("#") == shown, "\(open.keys.stringValue)")
    #expect(open.keys.stringValue.contains("> "))
}

extension OneAtATime {
    /// With no databases and none in the library, the Filter field goes, as Skills' does over its empty list; the +
    /// stays where it was.
    @Test func theDatabasesFilterGoesWithNothingToFilter() async throws {
        _ = testHome
        let app = AppModel(builtins: [])
        app.workbench.workspaceId = "w"
        let panel = DatabasesPanel(app: app)
        let window = window(for: panel)
        let field = try #require(views(NSSearchField.self, in: panel.view).first)
        let add = try #require(views(IconButton.self, in: panel.view).first { $0.toolTip == "Add Database…" })
        let place = add.convert(add.bounds, to: nil)
        #expect(!field.isHidden)
        app.land(DatabasesEvent(worktree: "w", databases: [], runs: [], library: []))
        #expect(try await waitFor { field.isHidden })
        panel.view.layoutSubtreeIfNeeded()
        #expect(!add.isHidden && add.convert(add.bounds, to: nil) == place)
        _ = window
    }

    /// Activity's empty state says what the panel is for, and when the first measure failed, its error offers Try
    /// Again.
    @Test func activitysEmptyStatesSayWhatAndOfferTryAgain() async throws {
        _ = testHome
        let app = AppModel(builtins: [])
        let vc = ActivityController(app: app)
        let window = window(for: vc)
        let empty = try #require(views(EmptyStateView.self, in: vc.view).first)
        func shown() -> [String] { views(NSTextField.self, in: empty).filter { !$0.isHidden }.map(\.stringValue) }
        func buttons() -> [String] {
            views(NSButton.self, in: empty).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.title)
        }
        app.land(ActivityEvent(usage: []))
        #expect(try await waitFor { shown().contains("No Sessions Running") })
        #expect(shown().count >= 2, "\(shown())")   // the title and a line under it
        app.land(ActivityEvent(error: "ps failed"))
        #expect(try await waitFor { shown().contains("ps failed") })
        #expect(buttons() == ["Try Again"])
        _ = window
    }

    /// With the project's name hidden, the folder's chip, whose plate shows at rest, stands a gap from the icon, as
    /// the name would; its words are its padding further in.
    @Test func theFolderStandsAGapFromTheIcon() async throws {
        _ = testHome
        let app = AppModel(builtins: [])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kelp-bar-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        app.repos = [Repo(id: "r", name: "x_post", path: dir.path)]
        app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: dir.path)]
        app.workbench.mainWorkspaceId = "w"
        let bar = WindowBar(app: app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: WindowBar.height), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.contentView = bar
        await mainActorTurns()
        bar.layoutSubtreeIfNeeded()
        let row = try #require(bar.icon.superview)
        let folder = try #require(
            views(PointerButton.self, in: row).first { !$0.isHidden && $0.title == dir.lastPathComponent })
        let name = try #require(views(NSTextField.self, in: row).first)
        #expect(name.isHidden)
        let cell = try #require(folder.cell as? NSButtonCell)
        #expect(folder.bare && folder.restFill == nil)   // plain words, no chip under them
        #expect(folder.frame.minX - bar.icon.frame.maxX == Metrics.gap, "\(folder.frame), \(bar.icon.frame)")
        #expect(cell.titleRect(forBounds: folder.bounds).minX >= WindowBar.chipPadding)
        _ = window
    }
}

/// A window that says whether it's in full screen, and counts the times it's asked to go there or back without going.
@MainActor private final class FullScreenProbe: NSWindow {
    var full = false, toggled = 0
    override var styleMask: NSWindow.StyleMask {
        get { full ? [.titled, .fullScreen] : [.titled] }
        set {}
    }
    override func toggleFullScreen(_ sender: Any?) { toggled += 1 }
}

/// A window left in full screen by a quit or an update comes back in full screen. One left in a window stays in a
/// window, and one already in full screen isn't toggled out of it.
@MainActor @Test(arguments: [(left: true, shown: false, toggles: 1), (false, false, 0), (true, true, 0)])
func aWindowLeftInFullScreenComesBackThere(left: Bool, shown: Bool, toggles: Int) throws {
    let suite = "kelp-test-full-screen-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let quit = FullScreenProbe(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
    quit.full = left
    MainWindowController.noteFullScreen(quit, in: defaults)
    let next = FullScreenProbe(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
    next.full = shown
    MainWindowController.comeBackInFullScreen(next, from: defaults)
    #expect(next.toggled == toggles)
}
