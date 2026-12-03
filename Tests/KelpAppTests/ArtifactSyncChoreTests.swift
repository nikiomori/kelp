import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinFiles
@testable import BuiltinRoutines
@testable import KelpKit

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
