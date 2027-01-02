import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-alone-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
private let dark = Worktree(id: "w2", repoId: "r1", branch: "dark-mode", path: atlas.path + "/dark")
private func chat(_ id: String, in workspace: String) -> Session {
    Session(id: id, worktreeId: workspace, cwd: "/", command: "claude", agent: "claude", status: .idle, title: id)
}

extension OneAtATime {
    /// A group with one chat is that chat's row, which says what only the group's branch holds, also when the daemon
    /// says it after the row was built. A second chat brings the group's row back over both.
    @Test func aGroupWithOneChatIsThatChatsRow() async throws {
        let (vc, o, window) = try makeSidebar(
            repos: [atlas], worktrees: [home, dark], sessions: [chat("Main", in: "w1"), chat("Dark", in: "w2")])
        defer { withExtendedLifetime(window) {} }
        #expect(vc.roots.first?.children.map(\.key) == ["a:Main", "a:Dark"])
        let row = o.row(forItem: try #require(vc.node("a:Dark")) as SidebarController.Node)
        func cell() throws -> SidebarCell {
            try #require(o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        }
        #expect(try cell().detail.isHidden)
        var git = GitEvent(
            worktree: "w2", changes: ["a", "b"].map { FileChange(path: $0, index: " ", worktree: "M") })
        (git.only, git.dirty) = (0, true)
        vc.app.land(git)
        #expect(try await waitFor(5) { try !cell().detail.isHidden })
        vc.view.layoutSubtreeIfNeeded()
        #expect(try cell().detail.stringValue == "2 files" && cell().detail.frame.width > 20)
        vc.app.sessions.append(chat("Darker", in: "w2"))
        #expect(try await waitFor(5) { vc.node("w:w2")?.children.map(\.key) == ["a:Dark", "a:Darker"] })
    }
}

/// The title bar leaves out a branch that says what the name does.
@MainActor
@Test(
    arguments: [
        ("Dark mode", "dark-mode", true), ("Dark mode", "ana/dark-mode", true), ("Dark mode", "Dark_Mode", true),
        ("Dark mode", "dark", false), ("Dark mode", "main", false), ("Dark mode", nil, false), ("", "", false)
    ] as [(String, String?, Bool)])
func theBarLeavesOutABranchNamedAsTheTitle(title: String, branch: String?, left: Bool) {
    #expect(WindowBar.repeats(title, branch: branch) == left)
}
