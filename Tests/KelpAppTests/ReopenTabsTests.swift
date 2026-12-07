import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinFiles
@testable import Daemon
@testable import KelpKit

extension OneAtATime {
    /// A tab chosen in the workspace on screen is a place Back goes to: after a file opens from the agent's tab, Back
    /// goes to the first tab. A tab an agent puts beside yours, and a tab chosen in a workspace that isn't on screen,
    /// aren't noted.
    @Test func aTabChosenOnScreenIsAPlaceBackGoesTo() async throws {
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n", "c.txt": "c\n"])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()
        let bench = rig.app.workbench, ws = rig.workspace.id
        bench.workspaceId = ws
        let area = EditorArea(app: rig.app, workspaceId: ws)
        area.arrangedByHand()
        let uris = [TabURI.file(rig.repo + "/a.txt"), TabURI.file(rig.repo + "/b.txt")]
        uris.forEach { area.open($0) }
        let tabs = try uris.map { uri in try #require(area.layout.tab(uri: uri)?.id) }
        #expect(Array(bench.history.places.suffix(2)) == tabs.map { .init(ws, tab: $0) })
        #expect(bench.visit(-1).map { bench.history.places[$0] } == .init(ws, tab: tabs[0]))
        area.showAside(TabURI.file(rig.repo + "/c.txt"), split: .right)
        #expect(bench.history.places.last == .init(ws, tab: tabs[1]))
        bench.workspaceId = nil
        area.select(tabs[0])
        #expect(bench.history.places.last == .init(ws, tab: tabs[1]))
    }

    /// A file comes back in its place, at the line it was on, and only once.
    @Test func aClosedFileComesBackInItsPlaceAtItsLine() async throws {
        let rig = try await AppRig(files: ["a.txt": "1\n2\n3\n4\n", "b.txt": "b\n"])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.arrangedByHand()
        let a = TabURI.file(rig.repo + "/a.txt"), b = TabURI.file(rig.repo + "/b.txt")
        area.open(a)
        area.open(b)
        let id = try #require(area.layout.tab(uri: a)?.id)
        _ = await area.closeTabAsking(id)
        #expect(area.layout.tab(uri: a) == nil)
        let closed = try #require(rig.app.workbench.closedTabs.all.first)
        #expect(closed.title == "a.txt")
        #expect(closed.index == 0)
        area.reopen(closed)
        #expect(area.layout.focusedGroup?.tabs.map(\.uri) == [closed.uri, b])
        #expect(area.layout.allTabs.count == 2)
    }

    /// What a Don't Save threw away isn't offered, and what Kelp closed itself isn't either.
    @Test func onlyWhatYouClosedIsRemembered() async throws {
        let rig = try await AppRig(files: ["a.txt": "a\n"])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        let a = TabURI.file(rig.repo + "/a.txt")
        area.open(a)
        _ = await area.closeTabAsking(try #require(area.layout.tab(uri: a)?.id), remember: false)
        area.open("untitled:1")
        _ = await area.closeTabAsking(try #require(area.layout.allTabs.first?.id))
        #expect(rig.app.workbench.closedTabs.all.isEmpty)
    }

    /// Closing a session's tab asks nothing, even while it works: it leaves the lists and runs on out of sight, and Undo
    /// within the minute brings back the same session in its place.
    @Test func aClosedSessionComesBackTheSameWithinTheMinute() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()   // the Agents built-in closes a session's tab
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        let s = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30")))
        rig.app.upsert(s)
        _ = try await rig.client.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
        #expect(try await waitFor { rig.app.session(s.id)?.status == .working })
        let uri = TabURI.session(s.id)
        area.open(uri)
        #expect(await area.closeTabAsking(try #require(area.layout.tab(uri: uri)?.id)))
        #expect(area.layout.tab(uri: uri) == nil)
        #expect(rig.app.session(s.id) == nil && rig.app.onHold[s.id] != nil)
        #expect(kill(s.pid, 0) == 0)
        let closed = try #require(rig.app.workbench.reopenableTabs.first)
        #expect(closed.title == rig.app.catalog.displayName(s), "\(closed.title)")   // its name, out of the lists
        area.reopen(closed)
        #expect(try await waitFor { area.layout.tab(uri: uri) != nil })
        #expect(rig.app.session(s.id)?.pid == s.pid)
        #expect(area.layout.allTabs.count == 1)
    }

    /// Past the minute a terminal comes back as a new shell, in the old one's tab: a run isn't run again.
    @Test func aClosedTerminalComesBackAsAShell() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()
        rig.daemon.sessions.live.holds.wait.withLock { $0 = 0.2 }
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        let s = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, agent: "shell")))
        rig.app.upsert(s)
        let uri = TabURI.session(s.id)
        area.open(uri)
        _ = await area.closeTabAsking(try #require(area.layout.tab(uri: uri)?.id))
        #expect(try await waitFor { rig.app.session(s.id)?.status == .exited })
        let closed = try #require(rig.app.workbench.closedTabs.all.first)
        area.reopen(closed)
        #expect(try await waitFor { area.layout.tab(uri: uri) == nil })
        #expect(area.layout.allTabs.count == 1)
        let now = try #require(area.layout.allTabs.first)
        let new = try #require(rig.app.session(TabURI.body(now.uri)))
        #expect(new.id != s.id && new.agent == "shell")
    }
}

extension OneAtATime {
    /// The last tab of a chat takes its row and the row's sessions with it: what you closed there survives, on the row shown
    /// instead, for ⇧⌘T to resume.
    @Test func aChatsLastTabCanStillComeBack() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let chat = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        let s = try await rig.client.call(SessionCreate(worktreeId: chat.id, agent: "shell"))
        _ = try await rig.client.call(SessionKill(id: s.id))
        let bench = rig.app.workbench
        bench.closedTabs.remember(
            ClosedTab(uri: TabURI.session(s.id), title: "Claude", workspace: chat.id, group: nil, index: nil))
        #expect(await bench.keepClosedTabs(of: chat, on: rig.workspace))
        _ = try await rig.client.call(WorktreeRemove(id: chat.id))
        #expect(bench.closedTabs.all.first?.workspace == rig.workspace.id)
        #expect(try await rig.client.call(SessionList()).first { $0.id == s.id }?.worktreeId == rig.workspace.id)
    }

    /// A session there that can't move (the row it would go to is archived): the chat must stay, or its record goes
    /// with it. One whose record is already gone has nothing to keep, and doesn't hold the chat.
    @Test func aClosedTabThatCantMoveKeepsItsChat() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let chat = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        let gone = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        _ = try await rig.client.call(WorktreeArchive(id: gone.id))
        let s = try await rig.client.call(SessionCreate(worktreeId: chat.id, agent: "shell"))
        _ = try await rig.client.call(SessionKill(id: s.id))
        rig.app.upsert(s)
        let bench = rig.app.workbench
        bench.closedTabs.remember(
            ClosedTab(uri: TabURI.session(s.id), title: "Claude", workspace: chat.id, group: nil, index: nil))
        #expect(await bench.keepClosedTabs(of: chat, on: gone) == false)
        #expect(bench.closedTabs.all.first?.workspace == chat.id)
        #expect(try await rig.client.call(SessionList()).first { $0.id == s.id }?.worktreeId == chat.id)

        let other = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        bench.closedTabs.remember(
            ClosedTab(uri: TabURI.session("no-such-session"), title: "Old", workspace: other.id, group: nil, index: nil)
        )
        #expect(await bench.keepClosedTabs(of: other, on: rig.workspace))
    }
}

extension OneAtATime {
    /// An empty group stays when the screen leaves it, as it was set up: it goes by itself only after a day with
    /// nothing in it. One with a tab, or on screen, stays however old.
    @Test func anEmptyGroupStaysADayAfterTheScreenLeftIt() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let app = rig.app, bench = rig.app.workbench, actions = WorkspaceActions(rig.app)
        await app.uiState.load()
        app.connected = true
        let empty = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        let full = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        let stale = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        var layout = bench.layouts[full.id]
        _ = layout.add("untitled:1", to: nil)
        bench.layouts[full.id] = layout
        let day = try #require(actions.emptyFor)
        actions.emptied(stale.id, now: Date(timeIntervalSinceNow: -2 * day))
        let open = { try await rig.client.call(WorktreeList(repoId: rig.project.id)).map(\.id) }
        // Leaving the empty group closes the one empty for two days, and not the one just left.
        actions.left(empty.id)
        #expect(try await waitFor { try await !open().contains(stale.id) })
        #expect(try await open().contains(empty.id))
        // A chat's own branch is a group with nothing in it, which its agent works in from the screen the chat is on.
        let chat = try await rig.client.call(SessionCreate(worktreeId: rig.workspace.id, agent: "shell"))
        app.upsert(chat)
        let made = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id)).map {
            var group = $0
            if group.id == made.id { group.madeBy = chat.id }
            return group
        }
        // Settings › Close empty groups says how long: Never keeps it, an hour is gone after two.
        actions.emptied(empty.id, now: Date(timeIntervalSinceNow: -7200))
        defer { app.settings.set(SettingKeys.closeEmptyGroups, nil) }
        app.settings.set(SettingKeys.closeEmptyGroups, "never")
        #expect(actions.closesAt(empty) == nil)
        app.settings.set(SettingKeys.closeEmptyGroups, "hour")
        #expect(try #require(actions.closesAt(empty)) < Date())
        app.settings.set(SettingKeys.closeEmptyGroups, nil)
        actions.closeIdle(now: Date(timeIntervalSinceNow: day + 60))
        #expect(try await waitFor { try await !open().contains(empty.id) })
        #expect(try await Set(open()).isSuperset(of: [full.id, rig.workspace.id, made.id]))
    }
}

extension OneAtATime {
    /// Two empty groups whose time ran out together: what was closed in the first goes to a group that stays, not to
    /// the second, which is closing too.
    @Test func groupsClosingTogetherKeepTheirClosedTabsOnOneThatStays() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let app = rig.app, actions = WorkspaceActions(rig.app)
        await app.uiState.load()
        app.connected = true
        let first = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        let second = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        #expect(app.workspaces(of: rig.project).map(\.id) == [rig.workspace.id, first.id, second.id])
        app.workbench.closedTabs.remember(
            ClosedTab(
                uri: TabURI.file(rig.repo + "/a.txt"), title: "a.txt", workspace: first.id, group: nil, index: nil))
        let day = try #require(actions.emptyFor)
        actions.closeIdle(now: Date(timeIntervalSinceNow: 2 * day))
        let open = { try await rig.client.call(WorktreeList(repoId: rig.project.id)).map(\.id) }
        #expect(try await waitFor { try await open() == [rig.workspace.id] })
        #expect(app.workbench.closedTabs.all.first?.workspace == rig.workspace.id)
    }
}

extension OneAtATime {
    /// A branch group with commits of its own never closes by itself, even when its time ran out before the list knew
    /// of them, and its countdown stops.
    @Test func aBranchWithWorkNeverClosesByItself() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let app = rig.app, actions = WorkspaceActions(rig.app)
        await app.uiState.load()
        app.connected = true
        let made = try await rig.client.call(
            WorktreeCreate(repoId: rig.project.id, branch: "work", tabs: false, setup: false))
        let branch = made.worktree
        try "b\n".write(toFile: branch.path + "/b.txt", atomically: true, encoding: .utf8)
        for args in [["add", "."], ["commit", "-qm", "work"]] { try Git.run(args, cwd: branch.path, remotes: .none) }
        app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        let later = Date(timeIntervalSinceNow: 2 * (try #require(actions.emptyFor)))
        #expect(try #require(actions.closesAt(branch)) < later)   // nothing told the list of its commits yet
        actions.closeIdle(now: later)
        #expect(try await waitFor { actions.closesAt(branch) == nil })
        #expect(try await rig.client.call(WorktreeList(repoId: rig.project.id)).contains { $0.id == branch.id })
    }
}

extension OneAtATime {
    /// A branch group whose work can't be told (its folder gone) never closes by itself, and its countdown stops.
    @Test func aBranchWhoseWorkCantBeToldStopsCountingDown() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let app = rig.app, actions = WorkspaceActions(rig.app)
        await app.uiState.load()
        app.connected = true
        let made = try await rig.client.call(
            WorktreeCreate(repoId: rig.project.id, branch: "gone", tabs: false, setup: false))
        try FileManager.default.removeItem(atPath: made.worktree.path)
        app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        let later = Date(timeIntervalSinceNow: 2 * (try #require(actions.emptyFor)))
        #expect(try #require(actions.closesAt(made.worktree)) < later)
        actions.closeIdle(now: later)
        #expect(try await waitFor { actions.closesAt(made.worktree) == nil })
        #expect(try await rig.client.call(WorktreeList(repoId: rig.project.id)).contains { $0.id == made.worktree.id })
    }
}

extension OneAtATime {
    /// Close Other Tabs makes one banner for the lot, and its one Undo puts every tab back in its place: the held
    /// sessions as the same processes, the file as it was.
    @Test func tabsClosedTogetherComeBackWithOneUndo() async throws {
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n"])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()   // the Agents built-in closes a session's tab
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.arrangedByHand()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = area.view
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        var sessions: [Session] = []
        for _ in 0..<2 {
            let s = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30")))
            rig.app.upsert(s)
            sessions.append(s)
        }
        let uris = [
            TabURI.session(sessions[0].id), TabURI.file(rig.repo + "/a.txt"), TabURI.file(rig.repo + "/b.txt"),
            TabURI.session(sessions[1].id)
        ]
        uris.forEach { area.open($0) }
        #expect(area.layout.allTabs.map(\.uri) == uris)
        let kept = try #require(area.layout.tab(uri: uris[2])?.id)
        let earlier = banners()   // a banner goes to the main window, or else the first one on screen
        let back = await area.closeTogether(area.tabs(beside: kept))
        #expect(area.layout.allTabs.map(\.uri) == [uris[2]])
        #expect(back.map(\.uri) == [uris[3], uris[1], uris[0]])   // the last closed first
        #expect(banners().filter { !earlier.contains($0) } == ["Closed 3 tabs: \(back[2].title), a.txt and 1 more."])
        for s in sessions { #expect(rig.app.onHold[s.id] != nil && kill(s.pid, 0) == 0) }
        await area.reopenInPlace(back)
        #expect(area.layout.allTabs.map(\.uri) == uris)
        for s in sessions { #expect(rig.app.session(s.id)?.pid == s.pid) }
    }

    /// ⇧⌘T after Close Other Tabs brings the whole set back at once, each tab in its place, as the banner's Undo does;
    /// the next ⇧⌘T brings the tab closed before it. Recently Closed still lists each tab.
    @Test func reopeningBringsBackTabsClosedTogetherWhole() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n", "c.txt": "c\n", "d.txt": "d\n"])
        let app = rig.app, main = MainWindowController(app: rig.app)
        defer {
            withExtendedLifetime(main) {}
            rig.done()
        }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        let uris = ["a", "b", "c", "d"].map { TabURI.file(rig.repo + "/\($0).txt") }
        uris.forEach { area.open($0) }
        _ = await area.closeTabAsking(try #require(area.layout.tab(uri: uris[3])?.id))
        await area.closeTogether(area.tabs(beside: try #require(area.layout.tab(uri: uris[1])?.id)))
        #expect(area.layout.allTabs.map(\.uri) == [uris[1]])
        #expect(app.workbench.reopenableTabs.map(\.uri) == [uris[2], uris[0], uris[3]])
        app.workbench.reopenClosedTab()
        #expect(try await waitFor { area.layout.allTabs.map(\.uri) == Array(uris.prefix(3)) })
        app.workbench.reopenClosedTab()
        #expect(try await waitFor { area.layout.allTabs.map(\.uri) == uris })
        #expect(app.workbench.reopenableTabs.isEmpty)
    }
}

/// The banners standing in the app's windows, by their text.
@MainActor private func banners() -> [String] {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    let views = NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(all)
    return views.filter { String(describing: type(of: $0)) == "BannerCard" }.map {
        all($0).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " ")
    }
}

/// A row is the names of tabs closed together, and the banner says them.
@Test(arguments: [
    (["zsh"], "Closed “zsh”."),
    (["npm run dev", "zsh"], "Closed 2 tabs: npm run dev and zsh."),
    (["npm run dev", "zsh", "README.md", "claude"], "Closed 4 tabs: npm run dev, zsh and 2 more.")
])
@MainActor func tabsClosedTogetherAreNamedOnOneBanner(names: [String], banner: String) {
    #expect(EditorArea.closedWords(names) == banner)
}
