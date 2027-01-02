import AppKit
import Core
import DesignKit
import Testing
import WorkbenchKit

@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A window that is never shown, with its pointer where the test puts it: nowhere near, until then. The Mac's own is in
/// the user's hand, which may move it while the test runs.
final class PointerWindow: NSWindow {
    var pointer = NSPoint(x: -1000, y: -1000)
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

/// A window in front with the pointer where a test puts it.
final class PointedWindow: NSWindow {
    var pointer = NSPoint(x: -1, y: -1)
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    override var isKeyWindow: Bool { true }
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

/// A window that isn't shown, with `pane` and an empty pane beside it, each `width` wide.
@MainActor func halves(_ pane: NSView, _ width: CGFloat) -> NSWindow {
    let split = EqualizingSplitView(frame: NSRect(x: 0, y: 0, width: 2 * width + 1, height: 600))
    (split.isVertical, split.dividerStyle) = (true, .thin)
    let window = NSWindow(contentRect: split.frame, styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = split
    for half in [pane, NSView()] {
        half.frame.size = NSSize(width: width, height: 600)
        split.addArrangedSubview(half)
    }
    window.layoutIfNeeded()
    return window
}

/// Makes the window as wide as a drag of its edge does, so that each half is `width`.
@MainActor func drag(_ window: NSWindow, to width: CGFloat) {
    window.setContentSize(NSSize(width: 2 * width + 1, height: 600))
    window.layoutIfNeeded()
}

@MainActor func withSidebar(
    repos: [Repo], worktrees: [Worktree], sessions: [Session], settings: [String: JSONValue] = [:],
    _ check: @MainActor (SidebarController, NSOutlineView) throws -> Void
) throws {
    let (vc, o, window) = try makeSidebar(repos: repos, worktrees: worktrees, sessions: sessions, settings: settings)
    try withExtendedLifetime(window) { try check(vc, o) }
}

/// A sidebar in a window that is never shown, for a test that awaits what the sidebar does on a later turn. The window
/// has to be kept for as long as the sidebar is used.
@MainActor func makeSidebar(
    repos: [Repo], worktrees: [Worktree], sessions: [Session], settings: [String: JSONValue] = [:]
) throws -> (SidebarController, NSOutlineView, NSWindow) {
    _ = testHome
    let m = AppModel(builtins: Builtins.tested)
    if !settings.isEmpty { m.settings.apply(settings) }
    m.repos = repos
    m.worktrees = worktrees
    m.sessions = sessions
    let vc = SidebarController(app: m)
    let window = PointerWindow(
        contentRect: NSRect(x: 0, y: 0, width: 280, height: 600), styleMask: [.titled], backing: .buffered, defer: true)   // never shown
    window.contentViewController = vc
    vc.view.frame = NSRect(x: 0, y: 0, width: 280, height: 600)
    vc.view.layoutSubtreeIfNeeded()
    return (vc, try #require(outline(in: vc.view)), window)
}

@MainActor func outline(in v: NSView) -> NSOutlineView? {
    if let o = v as? NSOutlineView { return o }
    for s in v.subviews { if let o = outline(in: s) { return o } }
    return nil
}

/// The titles of the menu of the list's `row`, as a right-click opens it.
@MainActor func rowMenu(_ vc: SidebarController, _ o: NSOutlineView, row: Int) throws -> NSMenu {
    let rect = o.rect(ofRow: row), at = o.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    let click = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    let menu = try #require(o.menu(for: click))
    vc.menuNeedsUpdate(menu)
    return menu
}

/// The words of the banners standing in the app's windows.
@MainActor func bannerWords() -> [String] {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    let views = NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(all)
    return views.filter { String(describing: type(of: $0)) == "BannerCard" }.flatMap {
        all($0).compactMap { ($0 as? NSTextField)?.stringValue }
    }
}

/// The main window with its lists and panels open, a project with two chats in it, and room for a page beside them.
@MainActor final class HalvesRig {
    let delegate = AppDelegate(builtins: Builtins.tested), main: MainWindowController, window: NSWindow, hand: Hand
    var app: AppModel { delegate.app }
    var bench: Workbench { app.workbench }
    /// Where the wall is, from the window's left edge.
    var wall: CGFloat { main.editors.view.convert(main.editors.view.bounds, to: nil).maxX }
    var page: NSRect { main.halves.page.map { $0.convert($0.bounds, to: nil) } ?? .zero }

    /// `asLeft`: with the panels as the rig before it left them.
    init(width: CGFloat = 1800, icons: String = "side", project: Bool = true, asLeft: Bool = false) throws {
        _ = testHome
        if Motion.pinned == nil { Motion.pinned = false }   // CI's runners ask for less motion
        let app = delegate.app
        app.extensions.reload()
        app.settings.apply([
            SettingKeys.inspectorIconsPosition.key: .string(icons), SettingKeys.panelOrder.key: .array([]),
            SettingKeys.inspectorAutoHide.key: false, SettingKeys.sidebarAutoHide.key: false
        ])
        if !asLeft {
            (app.workbench.panelClosed, app.workbench.inspectorPanel) = (false, "files")
            (app.workbench.tabsClosed, app.workbench.panelOfChats) = (false, nil)
        }
        main = MainWindowController(app: app)
        window = try #require(main.window)
        hand = Hand(window: window)
        window.setContentSize(NSSize(width: width, height: 900))
        if project {
            app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
            app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "main", path: "/tmp/atlas")]
            app.sessions = ["s1", "s2"].map {
                var chat = Session(id: $0, worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude")
                (chat.title, chat.titleManual) = ("Chat " + $0, true)
                return chat
            }
            app.workbench.show(workspace: "a")
        }
        for side in main.sides { side.item.isCollapsed = false }
        lay()
        main.split.splitView.setPosition(220, ofDividerAt: 0)
        main.split.splitView.setPosition(width - 300, ofDividerAt: 1)
        lay()
    }
    func lay() { for _ in 0..<2 { window.contentView?.layoutSubtreeIfNeeded() } }
    /// A third chat is the one in use: it stands at a page's edge, and the pills at the top count the two others.
    func useAnother() {
        app.sessions.append(Session(id: "s3", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude"))
        bench.lastSession = "s3"
    }
    func see(_ sight: Sight) {
        bench.see(sight)
        lay()
    }
    func end() {
        // Kept for the next window, and for the next run.
        (bench.panelClosed, bench.inspectorPanel, bench.tabsClosed, bench.panelOfChats) = (false, "files", false, nil)
        // A group's own window left open would take the sheets of the tests after it.
        for group in app.worktrees where bench.inOwnWindow(group.id) { bench.returnToMain(group.id) }
        window.orderOut(nil)
        Motion.pinned = nil
    }
}
