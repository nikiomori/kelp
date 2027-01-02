import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A screen's open web pages in the sidebar: one row that folds them after the screen's files, and a row for each page
// with the logo of the agent that has it and its speaker.
private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-pages-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
private let chat = Session(
    id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Fix login")

/// The sidebar with two tabs on one address and one elsewhere, after a file. `check` gets the pages' tab ids.
@MainActor private func withPages(
    _ check: @MainActor (SidebarController, NSOutlineView, [String]) throws -> Void
) throws {
    try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat]) { vc, o in
        try check(vc, o, openPages(in: vc))
    }
}
@MainActor private func openPages(in vc: SidebarController) -> [String] {
    vc.app.extensions.reload()   // the browser says which tabs are pages
    vc.filesOpen = []
    vc.app.workbench.layouts["w1"].add(TabURI.file(atlas.path + "/a.swift"))
    let tabs = ["http://localhost:5173/", "http://localhost:5173/", "https://radio.example/"].map {
        vc.app.workbench.layouts["w1"].add($0).id
    }
    vc.refresh(moving: false)
    return tabs
}

/// A tab that says its title and its sound, as a page's does.
@MainActor private final class StandInPage: SoundingTab {
    let view = NSView(), uri = "https://kelp.example/", icon: NSImage? = nil
    let title: String, sound: TabSound?
    init(_ title: String, _ sound: TabSound?) { (self.title, self.sound) = (title, sound) }
    func toggleSound() {}
    func focus() {}
}
@MainActor private func look(_ title: String, _ sound: TabSound? = nil) -> TabLook {
    TabLook(StandInPage(title, sound))
}

@MainActor private func cells(_ o: NSOutlineView) -> [SidebarCell] {
    (0..<o.numberOfRows).compactMap { o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell }
}

extension OneAtATime {
    /// The pages start folded under "3 open pages", after the files. Open, each tab has a row, two on one address
    /// too, named by its site until the page is made and by its title then.
    @Test func aScreensOpenPagesFoldUnderOneRowAfterItsFiles() throws {
        try withPages { vc, o, tabs in
            #expect(
                cells(o).map(\.title.stringValue)
                    == ["Atlas", "Fix login", "1 open files", "3 open pages"])
            o.expandItem(try #require(vc.node("b:w1")) as SidebarController.Node)
            #expect(vc.filesOpen == ["b:w1"])
            #expect(cells(o).suffix(3).map(\.title.stringValue) == ["localhost", "localhost", "radio.example"])
            vc.app.workbench.pageLooks[tabs[1]] = look("Northwind Coffee")
            vc.refresh(moving: false)
            #expect(cells(o).suffix(3).map(\.title.stringValue) == ["localhost", "Northwind Coffee", "radio.example"])
            let page = try #require(cells(o).last)
            page.hovering = true
            page.showAction()
            #expect(!page.action.isHidden && page.action.toolTip == String(localized: "Close Page"))
        }
    }

    /// The line is under the row of the page in front, the second of two on one address here; folded, under the row
    /// that holds it.
    @Test func thePageInFrontIsTheRowYoureOn() throws {
        try withPages { vc, o, tabs in
            vc.app.workbench.workspaceId = "w1"
            o.expandItem(try #require(vc.node("b:w1")) as SidebarController.Node)
            vc.app.workbench.layouts["w1"].select(tabs[1])
            vc.syncSelection()
            #expect((o.item(atRow: o.selectedRow) as? SidebarController.Node)?.key == "t:w1|" + tabs[1])
            o.collapseItem(try #require(vc.node("b:w1")) as SidebarController.Node)
            #expect((o.item(atRow: o.selectedRow) as? SidebarController.Node)?.key == "b:w1")
        }
    }

    /// A page's row has the logo of the agent that has it, and its speaker. Folded, the row over them shows both; a
    /// page that plays wins over one that is muted. Open, it leaves them to the pages.
    @Test func aFoldedRowShowsTheMarksOfWhatItHides() throws {
        try withPages { vc, o, tabs in
            let app = vc.app, agents = AgentPages.of(app)
            agents.drives(
                "p", .init(session: "a", subagent: nil, workspace: "w1", tab: tabs[0]),
                handle: BrowserTab(uri: TabURI.agentPage("about:blank"), app: app))
            app.workbench.pageLooks = [
                tabs[1]: look("Ad", .muted), tabs[2]: look("Lo-fi radio", .playing)
            ]
            vc.refresh(moving: false)
            let fold = try #require(cells(o).last)
            fold.update()
            #expect(!fold.driver.isHidden && !fold.heard.isHidden)
            #expect(fold.heard.image?.accessibilityDescription == TabSound.playing.icon?.accessibilityDescription)
            o.expandItem(try #require(vc.node("b:w1")) as SidebarController.Node)
            fold.update()
            #expect(fold.driver.isHidden && fold.heard.isHidden)
            let rows = cells(o).suffix(3)
            #expect(rows.map(\.driver.isHidden) == [false, true, true])
            #expect(rows.map(\.speaker.toolTip) == [nil, TabSound.muted.action, TabSound.playing.action])
            #expect(rows.map(\.speaker.isHidden) == [true, false, false])
        }
    }

    /// The page on screen says what it weighs at its row's end. A sleeping one says so instead, dimmed, under its name.
    @Test func aPagesRowSaysWhatItWeighsAndThatItSleeps() throws {
        try withPages { vc, o, tabs in
            var front = look("Northwind Coffee"), asleep = look("Docs", .muted)
            front.weight = "210 MB"
            asleep.weight = "90 MB"
            asleep.fellAsleep()
            vc.app.workbench.pageLooks = [tabs[0]: front, tabs[1]: asleep]
            o.expandItem(try #require(vc.node("b:w1")) as SidebarController.Node)
            let rows = cells(o).suffix(3)
            rows.forEach { $0.update() }
            #expect(rows.map(\.title.stringValue) == ["Northwind Coffee", "Docs", "radio.example"])
            #expect(rows.map(\.trailing.stringValue) == ["210 MB", String(localized: "asleep"), ""])
            #expect(rows.map { $0.alphaValue < 1 } == [false, true, false] && rows.allSatisfy(\.speaker.isHidden))
        }
    }

    /// A page's news (it weighs something else every few seconds) goes to its own row and the row that folds it, not to
    /// every row of the list.
    @Test func aPagesNewsUpdatesOnlyItsRows() async throws {
        let (vc, o, window) = try makeSidebar(repos: [atlas], worktrees: [home], sessions: [chat])
        window.orderFrontRegardless()   // only a list on screen has rows (never seen: unseen.c)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 280, height: 600))   // on screen it took the list's smallest size
        let tabs = openPages(in: vc)
        o.expandItem(try #require(vc.node("b:w1")) as SidebarController.Node)
        vc.view.layoutSubtreeIfNeeded()
        func row(_ index: Int) -> SidebarCell? {
            o.view(atColumn: 0, row: index, makeIfNecessary: false) as? SidebarCell
        }
        #expect(try await waitFor { row(4)?.title.stringValue == "localhost" })
        for _ in 0..<3 { await mainActorTurns() }   // the list hears that the pages came, and tells every row
        let others = try (0..<3).map { try #require(row($0)) }
        others.forEach { $0.title.stringValue = "as it was" }
        var docs = look("Docs")
        docs.weight = "210 MB"
        vc.app.workbench.pageLooks = [tabs[0]: docs]
        #expect(try await waitFor { row(4)?.trailing.stringValue == "210 MB" })
        #expect(row(4)?.title.stringValue == "Docs")
        #expect(others.map(\.title.stringValue) == Array(repeating: "as it was", count: 3))
    }

    /// A group with pages says what else is open there, and not the pages again.
    @Test func aGroupsLineLeavesItsPagesToTheirRow() throws {
        let group = Worktree(
            id: "w2", repoId: "r1", branch: "main", path: atlas.path + "/g", createdAt: Date(timeIntervalSince1970: 1))
        try withSidebar(repos: [atlas], worktrees: [home, group], sessions: [chat]) { vc, o in
            vc.app.extensions.reload()
            for uri in [TabURI.session("t1"), "https://radio.example/"] { vc.app.workbench.layouts["w2"].add(uri) }
            vc.refresh(moving: false)
            let row = o.row(forItem: try #require(vc.node("w:w2")) as SidebarController.Node)
            let screen = try #require(o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
            screen.update()
            #expect(screen.detail.stringValue == String(localized: "Terminal"))
        }
    }
}
