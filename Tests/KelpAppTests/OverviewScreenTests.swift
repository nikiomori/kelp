import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// Agents Overview is a screen of its own: one for every project, with a row over them while it's open.

private let overview = "overview:"
private let title = String(localized: "Agents Overview")

/// A main window with two projects and chats outside them, `a` on screen.
@MainActor private final class Screens {
    let app: AppModel, main: MainWindowController
    var wb: Workbench { app.workbench }
    var sidebar: SidebarController { main.sidebar }

    init(tabs: [String: String] = [:]) {
        _ = testHome
        app = AppModel(builtins: Builtins.tested)
        // Overview's row hidden, so it's there only while the screen is open; the panel, whatever another test left.
        app.settings.apply([SettingKeys.inspectorAutoHide.key: false, SettingKeys.overviewRow.key: false])
        app.extensions.reload()
        app.repos = [
            Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-ov-atlas"),
            Repo(id: "r2", name: "Beacon", path: "/tmp/kelp-ov-beacon"),
            Repo(id: "r0", name: "Scratch", path: NoProject.path)
        ]
        app.worktrees = zip(["a", "b", "c"], app.repos).map { id, repo in
            Worktree(id: id, repoId: repo.id, branch: "main", path: repo.path)
        }
        for (id, uri) in tabs { app.workbench.layouts[id].add(uri) }
        main = MainWindowController(app: app)
        // Not at the size another test's window was left at: in a narrow one the inspector steps aside by itself.
        main.window?.setFrameAutosaveName("")
        main.window?.setContentSize(NSSize(width: 1440, height: 900))
        app.workbench.show(workspace: "a")
    }

    /// The keys of the rows that are roots, and of the one picked, in the projects' list.
    var rows: [String] { sidebar.roots.map(\.key) }
    func picked(_ list: SidebarController?) -> String? {
        (list?.outline.item(atRow: list?.outline.selectedRow ?? -1) as? SidebarController.Node)?.key
    }
    var inspectorOpen: Bool { !main.right.item.isCollapsed }
}

extension OneAtATime {
    /// Its command shows the one screen from any project, and no project gets a tab. Going to a project leaves it open,
    /// as it was; closing it brings back what was behind it.
    @Test func overviewIsOneScreenForEveryProject() throws {
        let s = Screens()
        s.app.extensions.run("agents.overview")
        #expect(s.wb.page == overview && s.wb.workspaceId == "a")
        #expect(s.main.window?.title == title)
        let shown = try #require(s.main.editors.page?.view)
        s.wb.show(workspace: "b")
        #expect(s.wb.page == nil && s.wb.screens == [overview] && shown.window == nil)
        s.wb.open(overview)
        #expect(s.wb.page == overview && s.wb.screens == [overview])
        #expect(s.main.editors.page?.view === shown)
        #expect(["a", "b", "c"].allSatisfy { s.wb.layouts[$0].allTabs.isEmpty })
        s.app.extensions.run("editor.closeTab")
        #expect(s.wb.page == nil && s.wb.screens.isEmpty && s.wb.workspaceId == "b")
        s.wb.open(overview)
        #expect(s.main.editors.page?.view !== shown)
    }

    /// Its row stands over the projects while it's open, picked while it's on screen, when no project's or chat's is.
    @Test func overviewsRowIsOverTheProjectsWhileItIsOpen() async throws {
        let s = Screens()
        s.wb.show(workspace: "c")   // Chats' list picks its row
        #expect(try await waitFor(3) { s.picked(s.sidebar.chats) != nil })
        #expect(s.rows == ["p:r1", "p:r2"])
        s.wb.open(overview)
        #expect(try await waitFor(3) { s.picked(s.sidebar) == "s:" + overview && s.picked(s.sidebar.chats) == nil })
        #expect(s.rows == ["s:" + overview, "p:r1", "p:r2"])
        s.wb.show(workspace: "b")
        #expect(try await waitFor(3) { s.picked(s.sidebar) == "p:r2" })
        #expect(s.rows.first == "s:" + overview)
        // The row, clicked, goes back to it; its ✕ closes it.
        s.sidebar.outline.selectRowIndexes([0], byExtendingSelection: false)
        #expect(s.wb.page == overview)
        let cell = try #require(
            s.sidebar.outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SidebarCell)
        #expect(cell.title.stringValue == title && cell.icon.image != nil)
        cell.acted()
        #expect(s.wb.page == nil)
        #expect(try await waitFor(3) { s.rows == ["p:r1", "p:r2"] && s.picked(s.sidebar) == "p:r2" })
    }

    /// The bar over the list narrows it to one project; Overview is no project's, so its row stays.
    @Test func overviewsRowStaysWhenTheListIsNarrowedToAProject() {
        let s = Screens()
        s.wb.open(overview)
        s.app.settings.apply([SettingKeys.projectsBar.key: true])
        s.sidebar.scope = "r1"
        s.sidebar.refresh(moving: false)
        #expect(s.rows == ["s:" + overview, "p:r1"])
    }

    /// An agent's `kelp open` never takes what's on screen: here it only gives Overview its row.
    @Test(arguments: [false, true]) func anAgentOpensOverviewBehindWhatIsOnScreen(elsewhere: Bool) {
        let s = Screens()
        if elsewhere { s.wb.openInBackground(overview, workspace: "b") } else { s.wb.showAside(overview) }
        #expect(s.wb.page == nil && s.wb.workspaceId == "a" && s.wb.screens == [overview])
        #expect(["a", "b"].allSatisfy { s.wb.layouts[$0].allTabs.isEmpty })
    }

    /// An older Kelp left Overview in a project's tab: it goes, and the project's other tabs stay.
    @Test func aTabAnOlderKelpLeftIsGone() {
        let s = Screens(tabs: ["a": overview, "b": "usage:"])
        #expect(s.wb.layouts["a"].allTabs.isEmpty)
        s.wb.layouts["b"].add(overview)
        s.wb.show(workspace: "b")
        #expect(s.wb.layouts["b"].allTabs.map(\.uri) == ["usage:"])
    }

    /// The title bar names it, with no folder, branch or pull request of the project behind it, and a workspace brings
    /// them back.
    @Test func theTitleBarNamesOverviewAndNoProject() async throws {
        let s = Screens()
        let bar = s.main.bar
        s.wb.open(overview)
        #expect(try await waitFor(3) { bar.name.stringValue == title })
        #expect(!bar.context.isHidden && !bar.name.isHidden && bar.folder.isHidden && bar.branch.isHidden)
        s.wb.show(workspace: "b")
        #expect(try await waitFor(3) { !bar.folder.isHidden && bar.folder.title == "kelp-ov-beacon" })
        #expect(bar.name.stringValue != title || bar.name.isHidden)
    }

    /// The inspector is about a project, so it steps aside for Overview and comes back as it was left. Asked for a
    /// panel, the workspace comes back with it.
    @Test(arguments: [false, true]) func theInspectorStepsAsideForOverview(closed: Bool) async throws {
        let s = Screens()
        s.main.right.item.isCollapsed = closed
        s.wb.open(overview)
        #expect(try await waitFor(3) { s.main.onOwnScreen && !s.inspectorOpen })
        s.main.toggleInspectorPanel()   // ⌘E
        #expect(!s.inspectorOpen)
        s.wb.show(workspace: "a")
        #expect(try await waitFor(3) { !s.main.onOwnScreen && s.inspectorOpen == !closed })
        s.wb.open(overview)
        #expect(try await waitFor(3) { s.main.onOwnScreen })
        s.wb.showPanel("addons")
        #expect(s.wb.page == nil && s.wb.workspaceId == "a")
        #expect(try await waitFor(3) { s.inspectorOpen })
    }

    /// Quitting on Overview leaves the inspector as the user had it, because the window's columns are saved then.
    @Test(arguments: [false, true]) func quittingOnOverviewKeepsTheInspector(closed: Bool) async throws {
        let s = Screens()
        s.main.right.item.isCollapsed = closed
        s.wb.open(overview)
        #expect(try await waitFor(3) { s.main.onOwnScreen && !s.inspectorOpen })
        s.main.leaveFocusMode()
        #expect(s.inspectorOpen == !closed)
    }

    /// ⌃Tab goes back to it, as to any screen, until it's closed.
    @Test func controlTabGoesBackToOverview() throws {
        let s = Screens()
        s.wb.open(overview)
        s.wb.show(workspace: "b")
        #expect(s.wb.recentWorkspaces == ["b", overview, "a"])
        #expect(SwitcherRow.screen(overview, app: s.app)?.spoken == [title])
        let switcher = WorkspaceSwitcher(app: s.app)
        switcher.step(1)   // ⌃ isn't held, so it goes at once
        #expect(s.wb.page == overview)
        s.wb.close(screen: overview)
        switcher.step(1)
        #expect(s.wb.page == nil && s.wb.workspaceId == "a")
    }
}
