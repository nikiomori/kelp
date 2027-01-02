import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-screen-atlas")

extension OneAtATime {
    /// An agent's news updates the rows that show it, not every row in the list (they were each told again, several times
    /// a second while agents work); the tree is built again only when a row comes, goes or moves.
    @Test func anAgentsNewsUpdatesOnlyItsRows() throws {
        var a = Session(
            id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "One")
        var kid = Session(id: "k", worktreeId: "w1", cwd: "/", command: "codex", agent: "codex", status: .working)
        kid.parent = "a"
        let b = Session(
            id: "b", worktreeId: "w2", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Two")
        let group = Worktree(id: "w2", repoId: "r1", branch: "feat", path: "/tmp/kelp-screen-atlas/w2")
        let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
        try withSidebar(repos: [atlas], worktrees: [own, group], sessions: [a, kid, b]) {
            vc, _ in
            // Its parent's row stands for it, under the project's, as b's does: each is alone on its screen.
            #expect(Set(vc.rows(showing: [kid]).map(\.key)) == ["a:a", "p:r1"])
            #expect(Set(vc.rows(showing: [b]).map(\.key)) == ["a:b", "p:r1"])
        }
        let place = SidebarController.place(a)
        a.title = "Renamed"
        a.status = .waiting
        #expect(SidebarController.place(a) == place)   // news: no rows move
        a.status = .exited
        #expect(SidebarController.place(a) != place)   // ended: its row goes
    }

    /// An agent's step leaves its project's icon as it was drawn. (A tint that is set again, the same one too, has it
    /// drawn again.)
    @Test func anAgentsStepDrawsNoProjectsIconAgain() throws {
        var a = Session(id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working)
        let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
        let (vc, o, window) = try makeSidebar(repos: [atlas], worktrees: [own], sessions: [a])
        window.orderFrontRegardless()   // only a list on screen has rows (never seen: unseen.c)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 280, height: 600))   // on screen it took the list's smallest size
        vc.view.layoutSubtreeIfNeeded()
        vc.sessionsChanged([a])
        let row = o.row(forItem: try #require(vc.node("p:r1")) as SidebarController.Node)
        let icon = try #require(o.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell).icon
        func isToBeDrawn(_ view: NSView) -> Bool {
            view.layer?.needsDisplay() == true || view.subviews.contains(where: isToBeDrawn)
        }
        CATransaction.flush()
        a.step = SessionStep(tool: "Edit", detail: "a.swift")
        vc.app.upsert(a)
        vc.sessionsChanged([a])
        #expect(!isToBeDrawn(icon))
        icon.contentTintColor = icon.contentTintColor
        #expect(isToBeDrawn(icon))
    }

    /// Only what changed since the rows last showed it is shown again.
    @Test func anAgentsNewsLeavesTheOtherRowsAlone() throws {
        var a = Session(id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working)
        a.title = "Fix login"
        var b = Session(id: "b", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working)
        b.title = "Write tests"
        let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
        let (vc, o, window) = try makeSidebar(repos: [atlas], worktrees: [own], sessions: [a, b])
        window.orderFrontRegardless()   // only a list on screen has rows (never seen: unseen.c)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 280, height: 600))   // on screen it took the list's smallest size
        vc.view.layoutSubtreeIfNeeded()
        func title(_ key: String) throws -> NSTextField {
            let row = o.row(forItem: try #require(vc.node(key)) as SidebarController.Node)
            return try #require(o.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell).title
        }
        vc.sessionsChanged([a, b])
        let (first, second) = (try title("a:a"), try title("a:b"))
        second.stringValue = "as it was"
        a.title = "Fix sign-in"
        vc.app.upsert(a)
        vc.sessionsChanged([a, b])
        #expect(first.stringValue == "Fix sign-in" && second.stringValue == "as it was")
        first.stringValue = "as it was"
        vc.sessionsChanged([a, b])
        #expect(first.stringValue == "as it was")   // nothing new
    }

    /// The built-ins are asked for the marks of the chats that have a row, not of every chat that ever ended, at each
    /// agent's news.
    @Test func onlyChatsWithARowAreAskedForMarks() throws {
        _ = testHome
        final class Asked { var ids: Set<String> = [] }
        let asked = Asked()
        let counting = Builtin("test.marks", "Marks", "", icon: "doc") { _ in
            Contributions(rowMarks: [
                { row in
                    if case .agent(let id) = row { asked.ids.insert(id) }
                    return []
                }
            ])
        }
        let app = AppModel(builtins: [counting])
        app.extensions.reload()
        app.sessions = [("on", AgentStatus.working), ("off", .exited), ("asleep", .paused)].map {
            Session(id: $0, cwd: "/", command: "claude", agent: "claude", status: $1)
        }
        let vc = SidebarController(app: app)
        try withExtendedLifetime(vc) {
            _ = vc.view
            #expect(asked.ids == ["on", "asleep"])
        }
    }

    /// Several of the things every row shows change at once when a chat comes. The rows are updated once for all of them.
    @Test func whatChangesTogetherUpdatesTheRowsOnce() async throws {
        _ = testHome
        final class Asked { var times = 0 }
        let asked = Asked()
        let counting = Builtin("test.marks", "Marks", "", icon: "doc") { _ in
            Contributions(rowMarks: [
                { _ in
                    asked.times += 1
                    return []
                }
            ])
        }
        let app = AppModel(builtins: [counting])
        app.extensions.reload()
        app.repos = [atlas]
        app.worktrees = [Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)]
        app.sessions = [Session(id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .idle)]
        let vc = SidebarController(app: app), window = NSWindow(contentViewController: vc)
        window.orderFrontRegardless()   // only a list on screen has rows (never seen: unseen.c)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 280, height: 600))   // on screen it took the list's smallest size
        vc.view.layoutSubtreeIfNeeded()
        for _ in 0..<5 { await mainActorTurns() }
        asked.times = 0
        vc.updateVisibleCells()
        let once = asked.times
        #expect(once > 0)
        app.arrangement.mutes = ["another": .distantFuture]
        app.workbench.timeUp = ["another"]
        #expect(try await waitFor { asked.times > once })
        for _ in 0..<5 { await mainActorTurns() }
        #expect(asked.times == once * 2)
    }

    /// A muted row's bell is a button: a click unmutes it, as the hover card's Unmute does.
    @Test func aMutedRowsBellUnmutesIt() throws {
        try withSidebar(
            repos: [atlas], worktrees: [Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)],
            sessions: []
        ) { vc, o in
            vc.app.arrangement.mute(["r1"], until: Mutes.forever)
            let cell = try #require(o.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SidebarCell)
            cell.update()
            #expect(!cell.muted.isHidden)
            click(cell.muted)
            #expect(vc.app.arrangement.mutedUntil(["r1"]) == nil)
        }
    }

    /// VoiceOver reads a group's row as one sentence: its name, whether it splits the screen or the code, and its
    /// chats when it has any. A project's row says its name and where it is, as its tooltip does.
    @Test func aGroupsAndAProjectsRowAreOneSentenceForVoiceOver() throws {
        let group = Worktree(
            id: "g", repoId: "r1", branch: "main", path: atlas.path, note: "Merge",
            createdAt: Date(timeIntervalSinceNow: 60))
        let worktrees = [
            Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path), group,
            Worktree(id: "b", repoId: "r1", branch: "feat", path: "/tmp/kelp-screen-atlas/b"),
            Worktree(id: "e", repoId: "r1", branch: "fix", path: "/tmp/kelp-screen-atlas/e")
        ]
        let chats = ["g", "g", "b", "b"].map {
            Session(worktreeId: $0, cwd: "/", command: "claude", agent: "claude", status: .working)
        }
        try withSidebar(repos: [atlas], worktrees: worktrees, sessions: chats) { _, o in
            let said: [String] = (0..<o.numberOfRows).compactMap {
                o.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityLabel()
            }
            for sentence in ["Merge, Group, 2 chats", "feat, Branch, 2 chats", "fix, Branch"] {
                #expect(said.contains(sentence), "\(said)")
            }
            #expect(said.contains { $0.hasPrefix("Atlas, /tmp/kelp-screen-atlas") }, "\(said)")
        }
    }
}
