import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Kelp's own chores (`Routine.chore`), such as the nightly artifact sync: their runs are put away when done, fail on
// their agent, live in a project on this Mac, and their group is none of the project's workspaces.

/// A bot a pause brings back, as Claude Code is.
private let bot = AgentManifest(
    id: "bot", name: "Bot", command: "/bin/sh", args: ["-c", "cat"], resumeArgs: ["--resume"])
/// Half a day from now: the daemon's own clock, running beside the test, never finds it due.
private var farOff: Int { (Calendar.current.component(.hour, from: Date()) + 12) % 24 * 60 }

/// The names of the events a client was sent, in order.
private final class Heard: @unchecked Sendable {
    private let l = NSLock()
    private var all: [String] = []
    func add(_ name: String) { l.withLock { all.append(name) } }
    var names: [String] { l.withLock { all } }
}

/// The nightly sync in `repo`, run by the bot and never due while the test runs.
private func sync(_ w: World, in repo: String? = nil) async throws -> Routine {
    var chore = Routine.artifactSync(repoId: repo ?? w.repo.id)
    (chore.agent, chore.time) = ("bot", farOff)
    return try await w.c.call(RoutineSet(routine: chore))
}

/// Ticks the routines' clock until the latest run is at `outcome`.
private func reached(_ outcome: Routine.Run.Outcome, _ w: World) async throws -> Bool {
    try await waitFor {
        w.d.workspaces.routines.tick(workspaces: w.d.workspaces, now: Date())
        return try await w.c.call(RoutineList()).runs.first?.outcome == outcome
    }
}

/// A chore's run, once done, is put away: read, so it waits in no Needs You line, and paused, so it holds nothing
/// overnight. While it asks it stays as it is, and while you watch it, it waits until you let go.
@Test func aChoresDoneRunIsPutAwayOnceNobodyWatches() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let sid = try #require(try await w.c.call(RoutineRun(id: try await sync(w).id)).sessionId)
    // An agent with hooks, or its quiet screen reads as done within seconds: on a busy runner, before the next line.
    _ = try await w.c.call(SessionHook(id: sid, event: "working"))
    _ = try await w.c.call(SessionAnnotate(id: sid, summary: "Allow the network?", status: "waiting"))
    #expect(try await reached(.asked, w))
    #expect(w.d.sessions.existing(sid) != nil)
    _ = try await w.c.call(SessionAttach(id: sid))   // you watch it finish
    _ = try await w.c.call(SessionAnnotate(id: sid, summary: "Every page is whole", status: "done"))
    #expect(try await reached(.done, w))
    #expect(try await waitFor { try w.d.store.session(sid)?.unread == false })
    #expect(try w.d.workspaces.routines.putAwayDone(now: Date()).isEmpty)
    _ = try await w.c.call(SessionDetach(id: sid))
    // Its record says paused once the program is gone, a moment after it leaves the running ones.
    #expect(
        try await waitFor {
            w.d.workspaces.routines.tick(workspaces: w.d.workspaces, now: Date())
            return try w.d.store.session(sid)?.status == .paused
        })
    #expect(w.d.sessions.existing(sid) == nil)
}

/// A chore's run whose agent sits at rest without starting on it (a login or a dialog nobody answers) fails, and the
/// agent fails with it, saying why: that brings it to Needs You and a banner, its group being in no list.
@Test func aChoresRunThatNeverStartsFailsOnItsAgent() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let run = try await w.c.call(RoutineRun(id: try await sync(w).id))
    let sid = try #require(run.sessionId)
    // An agent with hooks, or its quiet screen reads as done within seconds: on a busy runner, before the next line.
    _ = try await w.c.call(SessionHook(id: sid, event: "working"))
    try w.d.store.update(Routine.Run.self, run.id) { $0.started = Date() - Routines.neverStartedAfter - 60 }
    // At rest as the clock ticks: no await between, in which its prompt could be typed and read as work.
    _ = try SessionAnnotate(id: sid, summary: "", status: "idle").handle(w.d.sessions)
    #expect(try await reached(.failed, w))
    let agent = try #require(w.d.sessions.existing(sid)?.snapshot)
    #expect(agent.status == .error && agent.unread && agent.summary == "The agent didn’t start on it")
}

/// A chore belongs to no project: asked for in No Project, it's kept in a project on this Mac; a client that doesn't
/// know the field leaves it a chore; and removing its project moves it to another, where its next run makes a group.
@Test func aChoreLivesInAProjectOnThisMacAndOutlivesIt() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let scratch = try await w.c.call(ScratchEnsure())
    var chore = try await sync(w, in: scratch.repoId)
    #expect(chore.repoId == w.repo.id)
    (chore.chore, chore.enabled) = (nil, false)   // an older client, turning it off
    chore = try await w.c.call(RoutineSet(routine: chore))
    #expect(chore.chore == .artifactSync && !chore.enabled)

    let other = try await w.c.call(RepoAdd(path: try makeRepo()))
    _ = try await w.c.call(RoutineRun(id: chore.id))
    _ = try await w.c.call(RepoRemove(id: w.repo.id))
    let kept = try #require(try await w.c.call(RoutineList()).routines.first { $0.id == chore.id })
    #expect(kept.repoId == other.id && kept.worktreeId == nil && kept.chore == .artifactSync)
}

/// A chore's group is none of the project's workspaces: the project's own last one can't be archived or removed
/// beside it, and the group itself can go.
@Test func aChoresGroupIsNoneOfTheProjectsWorkspaces() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let own = try await firstWorkspace(w)
    let chore = try await sync(w)
    _ = try await w.c.call(RoutineRun(id: chore.id))
    let group = try #require(try await w.c.call(RoutineList()).routines.first?.worktreeId)
    await #expect(throws: RPCError.self) { try await w.c.call(WorktreeArchive(id: own.id)) }
    await #expect(throws: RPCError.self) { try await w.c.call(WorktreeRemove(id: own.id)) }
    _ = try await w.c.call(WorktreeArchive(id: group))
    #expect(try w.d.store.worktree(group)?.archived == true)
}

/// A chore's first run names its group to the app before the group's record goes out, already named after the chore,
/// so the group never shows in a list, even for a moment.
@Test func aChoresGroupIsKnownAsItsOwnBeforeItIsSeen() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let chore = try await sync(w)
    let heard = Heard()
    w.c.onNotification = { m, _ in heard.add(m) }
    _ = try await w.c.call(RoutineRun(id: chore.id))
    #expect(try await waitFor { heard.names.contains(Worktree.name) })
    let names = heard.names
    let routines = try #require(names.firstIndex(of: RoutinesEvent.name))
    #expect(routines < (names.firstIndex(of: Worktree.name) ?? 0))
    let group = try #require(try await w.c.call(RoutineList()).routines.first?.worktreeId)
    #expect(try w.d.store.worktree(group)?.note == chore.name)
}
