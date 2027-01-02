import AppKit
import Core
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// Settings › Sidebar › Projects: Recent. The quiet projects not opened for a week fold into one row at the end.
private let repos = ["Atlas", "Billing", "Docs", "Notes"].enumerated().map {
    Repo(id: "r\($0.offset)", name: $0.element, path: "/tmp/kelp-recent-\($0.element)")
}
private let screens = repos.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
private let chat = Session(
    id: "a", worktreeId: "wr0", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Fix login")

@MainActor private func names(_ o: NSOutlineView) -> [String] {
    (0..<o.numberOfRows).compactMap { (o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell)?.title }
        .map(\.stringValue)
}

extension OneAtATime {
    /// Atlas has a chat and Billing was opened two days ago, so they keep their rows; Docs, last opened two weeks ago,
    /// and Notes, never opened, fold under "2 older projects". A click opens the row and lists them after it; the
    /// next click folds it again. All lists every project.
    @Test func recentFoldsTheQuietProjectsNotOpenedForAWeek() throws {
        let settings: [String: JSONValue] = ["workbench.sidebar.projects": "recent"]
        try withSidebar(repos: repos, worktrees: screens, sessions: [chat], settings: settings) { vc, o in
            let now = Int(Date().timeIntervalSince1970)
            vc.app.uiState[ProjectsOpened.key] = .object(["r1": .int(now - 2 * 86_400), "r2": .int(now - 14 * 86_400)])
            vc.olderOpen = false
            vc.refresh(moving: false)
            #expect(names(o) == ["Atlas", "Fix login", "Billing", "2 older projects"])
            let older = try #require(vc.node("older"))
            vc.pressed(older)
            #expect(names(o) == ["Atlas", "Fix login", "Billing", "2 older projects", "Docs", "Notes"])
            vc.pressed(try #require(vc.node("older")))
            #expect(names(o).last == "2 older projects")
            vc.app.settings.apply(["workbench.sidebar.projects": "all"])
            vc.refresh(moving: false)
            #expect(names(o) == ["Atlas", "Fix login", "Billing", "Docs", "Notes"])
        }
    }

    /// Showing a project notes when, at most once an hour, so going back and forth writes nothing.
    @Test(arguments: [(1800.0, false), (3600, true), (86_400, true)])
    func aProjectOnScreenIsNotedAtMostHourly(after: TimeInterval, written: Bool) throws {
        try withSidebar(repos: repos, worktrees: screens, sessions: []) { vc, _ in
            let opened = ProjectsOpened(vc.app), start = Date(timeIntervalSince1970: 1_000_000_000)
            opened.note("r1", now: start)
            opened.note("r1", now: start + after)
            #expect(opened.times["r1"] == Int((written ? start + after : start).timeIntervalSince1970))
        }
    }

    /// A project noted counts as recent for a week; the one on screen always does.
    @Test(arguments: [(6.0, true), (8, false)])
    func aProjectIsRecentForAWeek(days: Double, recent: Bool) throws {
        try withSidebar(repos: repos, worktrees: screens, sessions: []) { vc, _ in
            let opened = ProjectsOpened(vc.app), start = Date(timeIntervalSince1970: 1_000_000_000)
            vc.app.workbench.workspaceId = "wr2"
            opened.note("r1", now: start)
            let now = start + days * 86_400
            #expect(opened.recent(now: now) == (recent ? ["r1", "r2"] : ["r2"]))
        }
    }
}
