import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

extension PlaceTabs.Split {
    /// Two tabs side by side.
    init(left: String, right: String, share: Double = 0.5) {
        self.init([left, right], as: .columns)
        (columns[0].part, columns[1].part) = (share, 1 - share)
    }
}

/// The browser as it stands in the main window.
@MainActor extension Workbench {
    /// Shows a page alone, with the panel of its tabs, in a window with the room for both: it comes as another test
    /// left it, smaller or with its panels put away.
    @discardableResult func openBrowser(width: CGFloat = 1440) throws -> BrowserPlace {
        mainWindow?.setContentSize(NSSize(width: width, height: 900))
        window?.right.item.isCollapsed = false   // open at once: the slide that opens it takes its time
        see(.web)
        showPanel(BrowserPlace.panel)
        window?.inspector.showSelected()   // now: it hears of the choice a turn later
        mainWindow?.contentView?.layoutSubtreeIfNeeded()
        return try #require(place as? BrowserPlace)
    }
}

/// The main window with its lists and panels open, a project with two chats in it, and room for a page beside them.
@MainActor final class HalvesRig {
    let delegate = AppDelegate(builtins: Builtins.all), main: MainWindowController, window: NSWindow, hand: Hand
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

extension BrowserPlace {
    /// Leaves a page alone in the window with the key, or puts back all that was there.
    @MainActor func toggleZoom(_ tab: BrowserTab) {
        if !room.isZoomed, let id = id(of: tab) { come(id) }
        run("view.maximizePane")
    }
}
