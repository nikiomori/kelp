import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import BuiltinRoutines
@_spi(Window) @testable import KelpKit

// The nightly artifact sync is Kelp's own chore: it shows in no project's list and on no Routines tab, Artifacts
// Overview's bar says how it went, and its chat opens where you are.

/// The Overview's line in each state of the sync: what it says after the count of pages, its mark, the chat Show Chat
/// opens, and the tooltip. A run missed while the Mac slept isn't the last sync.
@Test func theOverviewLineSaysHowTheSyncWent() throws {
    let cal = Calendar.current
    let now = try #require(cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date()))
    func at(_ hour: Int, _ minute: Int, days: Int = 0) throws -> Date {
        let day = try #require(cal.date(byAdding: .day, value: days, to: now))
        return try #require(cal.date(bySettingHour: hour, minute: minute, second: 0, of: day))
    }
    func t(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    var off = Routine.artifactSync(repoId: "r")
    off.id = "sync"
    let on = off
    off.enabled = false
    func run(_ outcome: Routine.Run.Outcome, ended: Date? = nil, summary: String = "") throws -> Routine.Run {
        Routine.Run(
            routineId: "sync", sessionId: "s", due: try at(3, 0), started: try at(3, 0), ended: ended, outcome: outcome,
            summary: summary)
    }
    let kept = "797 whole on this Mac", next = "next at \(t(try at(3, 0, days: 1)))"
    let yesterday = try at(3, 2, days: -1).formatted(.dateTime.month(.abbreviated).day())
    let rows: [(Routine?, [Routine.Run], OverviewSyncLine?)] = [
        (nil, [], nil),   // no nightly sync: the line is the count of pages alone
        (off, [], OverviewSyncLine(words: "\(kept) · nightly sync off")),
        (on, [], OverviewSyncLine(words: "\(kept) · \(next)")),
        (
            on, [try run(.done, ended: try at(3, 2))],
            OverviewSyncLine(words: "\(kept) · synced at \(t(try at(3, 2))), \(next)")
        ),
        (
            on, [try run(.missed), try run(.done, ended: try at(3, 2, days: -1))],
            OverviewSyncLine(words: "\(kept) · synced \(yesterday), \(next)")
        ),
        (on, [try run(.running)], OverviewSyncLine(words: "syncing since \(t(try at(3, 0)))…", status: .working)),
        (on, [try run(.asked)], OverviewSyncLine(words: "the sync asks you something", status: .waiting, chat: "s")),
        (
            on, [try run(.failed, ended: try at(3, 1), summary: "The agent ended before it finished.")],
            OverviewSyncLine(
                words: "the sync failed at \(t(try at(3, 1)))", status: .error, chat: "s",
                why: "The agent ended before it finished.")
        )
    ]
    for (routine, runs, line) in rows {
        #expect(OverviewSyncLine.of(routine, runs: runs, whole: 797, now: now, calendar: cal) == line)
    }
}

extension OneAtATime {
    /// The sync's group is in no project's list and the sync on no Routines tab; a project's own routine and groups
    /// are. The chat of a run opens in the group you are in and stays there, as one moved to another group does not.
    @Test func theSyncsGroupIsInNoListAndItsChatOpensWhereYouAre() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let app = rig.app, here = rig.workspace.id
        let chores = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        var sync = Routine.artifactSync(repoId: rig.project.id)
        (sync.id, sync.worktreeId) = ("sync", chores.id)
        let triage = Routine(id: "triage", name: "Triage", repoId: rig.project.id, agent: "claude", prompt: "x")
        let event = RoutinesEvent(routines: [sync, triage], runs: [])
        app.latest(RoutinesEvent.self).byKey[""] = event
        defer { app.latest(RoutinesEvent.self).byKey[""] = nil }
        #expect(app.workspaces(of: rig.project).map(\.id) == [here])
        #expect(event.routines(of: rig.project.id).map(\.id) == ["triage"])

        let chat = try #require(await app.call(SessionCreate(worktreeId: chores.id, command: "sleep 30")))
        app.upsert(chat)
        let area = EditorArea(app: app, workspaceId: here)
        area.open(TabURI.session(chat.id))
        area.reconcile()
        #expect(area.layout.tab(uri: TabURI.session(chat.id)) != nil)
        app.latest(RoutinesEvent.self).byKey[""] = RoutinesEvent(routines: [triage], runs: [])   // a group of the list
        area.reconcile()
        #expect(area.layout.tab(uri: TabURI.session(chat.id)) == nil)
        #expect(app.workspaces(of: rig.project).map(\.id) == [here, chores.id])
    }
}

/// Needs You leaves out a run of the sync that is done, which Kelp puts away, and keeps the one that asks or failed, as
/// it does a project's agent that finished.
@MainActor @Test func needsYouHasTheSyncOnlyWhenItAsksOrFailed() {
    let app = AppModel()
    app.worktrees = [
        Worktree(id: "w", repoId: "r", branch: "main", path: "/p"),
        Worktree(id: "sync", repoId: "r", branch: "main", path: "/p")
    ]
    var sync = Routine.artifactSync(repoId: "r")
    sync.worktreeId = "sync"
    app.latest(RoutinesEvent.self).byKey[""] = RoutinesEvent(routines: [sync], runs: [])
    func chat(_ id: String, _ group: String, _ status: AgentStatus) -> Session {
        var session = Session(id: id, worktreeId: group, cwd: "/p", command: "claude", agent: "claude", status: status)
        session.unread = true
        return session
    }
    app.sessions = [
        chat("done", "sync", .done), chat("asks", "sync", .waiting), chat("failed", "sync", .error),
        chat("mine", "w", .done)
    ]
    #expect(Set(AttentionQueue(app).sessions.map(\.id)) == ["asks", "failed", "mine"])
}

/// Nothing that goes to a group lands on the sync's. Here the project's first workspace is archived and the sync's
/// group is older than its second: the project's own screen is still the second, and the workspaces you can go to,
/// Quick Open's groups and agents, and the Dock strip leave the sync's group and its chats out. A run that failed
/// comes back through Quick Open's recents, and opens beside you, not in its group.
@MainActor @Test func nothingGoesToTheSyncsGroup() throws {
    _ = NSApplication.shared   // Quick Open lists the menus' commands too
    let bare = BareApp(), app = bare.app, repo = bare.project
    func group(_ id: String, _ days: Double, archived: Bool = false) -> Worktree {
        Worktree(
            id: id, repoId: repo.id, branch: "main", path: repo.path, archived: archived,
            createdAt: Date(timeIntervalSince1970: days * 86400))
    }
    let mine = group("mine", 3)
    app.worktrees = [group("first", 1, archived: true), group("sync", 2), mine]
    var sync = Routine.artifactSync(repoId: repo.id)
    sync.worktreeId = "sync"
    app.latest(RoutinesEvent.self).byKey[""] = RoutinesEvent(routines: [sync], runs: [])
    func chat(_ id: String, _ group: String, _ status: AgentStatus) -> Session {
        var session = Session(
            id: id, worktreeId: group, cwd: repo.path, command: "claude", agent: "claude", status: status)
        session.unread = status != .working
        return session
    }
    app.sessions = [chat("failed", "sync", .error), chat("asks", "sync", .waiting), chat("busy", "mine", .working)]
    app.workbench.workspaceId = mine.id
    app.land(FilesEvent(worktree: mine.id, paths: []))

    #expect(app.openWorkspaces.map(\.id) == ["mine"])
    #expect(app.groupName(mine) == nil)   // the project's own screen, which goes by the project's name
    let q = QuickOpen(app: app)
    q.collect()
    #expect(!q.all.contains { $0.kind == "Group" })
    #expect(q.all.filter { $0.kind == "Agent" }.compactMap(\.session?.id) == ["busy"])
    #expect(Set(q.recents.compactMap(\.session?.id)) == ["asks", "failed", "busy"])
    q.recents.first { $0.session?.id == "failed" }?.split?()
    #expect(app.workbench.workspaceId == mine.id)
    let strip = AgentStrip.state(app, putOff: [])
    #expect(strip.items.map(\.workspace) == ["mine"])
}

/// A run of the sync gets a banner when it asks or failed, as any agent does, and none when it's done: Kelp puts it
/// away. A chat read as it finished (a routine's quiet run) gets none either. Its chat opens where you are, and the list
/// stays on the profile it shows; another group's chat goes there.
@MainActor @Test func theSyncsChatsComeToYou() {
    let bare = BareApp(), app = bare.app
    app.worktrees += [
        Worktree(id: "sync", repoId: bare.project.id, branch: "main", path: bare.repo),
        Worktree(id: "other", repoId: bare.project.id, branch: "fix", path: bare.repo + "-fix")
    ]
    var sync = Routine.artifactSync(repoId: bare.project.id)
    sync.worktreeId = "sync"
    app.latest(RoutinesEvent.self).byKey[""] = RoutinesEvent(routines: [sync], runs: [])
    func chat(_ id: String, _ group: String, _ status: AgentStatus, read: Bool = false) -> Session {
        Session(
            id: id, worktreeId: group, cwd: bare.repo, command: "claude", agent: "claude", status: status,
            unread: !read)
    }
    let rows: [(Session, Bool)] = [
        (chat("done", "sync", .done), false), (chat("asks", "sync", .waiting), true),
        (chat("failed", "sync", .error), true), (chat("mine", "other", .done), true),
        (chat("quiet", "other", .done, read: true), false)
    ]
    for (session, banner) in rows {
        let old = chat(session.id, session.worktreeId ?? "", .working)
        #expect(Notifier.banners(session, after: old, away: app.isChore(session)) == banner, "\(session.id)")
    }
    app.sessions = rows.map(\.0)
    app.workbench.workspaceId = bare.workspace.id
    app.workbench.focus(session: "failed")
    #expect(app.workbench.workspaceId == bare.workspace.id)
    app.workbench.focus(session: "mine")
    #expect(app.workbench.workspaceId == "other")
}

extension OneAtATime {
    /// The Sync… sheet's box turns the nightly sync on, kept in the project you're in, then off and on again: one sync
    /// for the Mac, whatever is asked.
    @Test func theSyncBoxTurnsTheNightlySyncOnAndOff() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        func chores() async throws -> [Routine] {
            try await rig.client.call(RoutineList()).routines.filter { $0.chore == .artifactSync }
        }
        await OverviewSync.keep(rig.app, nightly: false)
        #expect(try await chores().isEmpty)   // nothing to turn off
        for nightly in [true, false, true] {
            await OverviewSync.keep(rig.app, nightly: nightly)
            let kept = try await chores()
            #expect(kept.count == 1 && kept.first?.enabled == nightly && kept.first?.repoId == rig.project.id)
        }
    }
}

/// What changed, in order, as `withObservationTracking` hears it.
private final class Changes: @unchecked Sendable {
    private let l = NSLock()
    private var all: [String] = []
    func add(_ name: String) { l.withLock { all.append(name) } }
    var names: [String] { l.withLock { all } }
}

extension OneAtATime {
    /// At launch the app knows which groups are Kelp's own chores before it has the groups, so the sidebar never shows
    /// the sync's group, even for a moment, and a chat of it open where you are isn't taken for one that moved away.
    @Test func theAppKnowsTheSyncsGroupBeforeTheGroups() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        _ = try await rig.client.call(RoutineSet(routine: .artifactSync(repoId: rig.project.id)))
        let app = AppModel(builtins: [])   // one that has heard of nothing yet, as at launch
        app.daemon.use(rig.client)
        let changes = Changes()
        withObservationTracking {
            _ = app.latest(RoutinesEvent.self) as RoutinesEvent?
        } onChange: {
            changes.add("routines")
        }
        withObservationTracking {
            _ = app.worktrees
        } onChange: {
            changes.add("groups")
        }
        await app.refresh()
        #expect(changes.names == ["routines", "groups"])
    }
}

/// Sync… while the nightly sync works or asks goes to that run's chat, rather than starting a second sync that would
/// write the same pages; a run that ended, or another routine's, doesn't count.
@MainActor @Test func syncWhileTheNightlySyncRunsGoesToItsChat() {
    let app = BareApp().app
    var sync = Routine.artifactSync(repoId: "r")
    sync.id = "sync"
    let rows: [(Routine.Run.Outcome, String, String?)] = [
        (.running, "sync", "s"), (.asked, "sync", "s"), (.done, "sync", nil), (.failed, "sync", nil),
        (.running, "triage", nil)
    ]
    for (outcome, routine, chat) in rows {
        let run = Routine.Run(routineId: routine, sessionId: "s", due: Date(), outcome: outcome)
        app.latest(RoutinesEvent.self).byKey[""] = RoutinesEvent(routines: [sync], runs: [run])
        #expect(OverviewSync.syncing(app) == chat, "\(outcome) of \(routine)")
    }
}
