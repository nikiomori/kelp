import Core
import CoreEvents
import Foundation
import GitKit
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// A running agent changes screens within its folder and goes on as it was; a checkout elsewhere is other files.
/// The moved record reaches the caller before the reply: the app finds the agent on its new screen as the reply lands,
/// without reading the list again.
@Test func anAgentMovesBetweenScreensOfItsFolder() async throws {
    let (d, c, _, repo) = try await world()
    defer { d.stop() }
    let workspace: Worktree = try await c.call(
        "workspace.create", .obj(["repoId": .string(repo.id)]), as: Worktree.self)
    let first = try #require(
        try await c.call("worktree.list", .obj(["repoId": .string(repo.id)]), as: [Worktree].self).first {
            $0.id != workspace.id
        })
    let s: Session = try await c.call(
        "session.create", .obj(["worktreeId": .string(first.id), "command": "sleep 60"]), as: Session.self)
    func now() async throws -> Session? { try await c.call("session.list", as: [Session].self).first { $0.id == s.id } }
    let heard = OSAllocatedUnfairLock<String?>(initialState: nil)
    c.onEvent = { e in if let e = e as? Session, e.id == s.id { heard.withLock { $0 = e.worktreeId } } }
    _ = try await c.call("session.move", .obj(["id": .string(s.id), "worktreeId": .string(workspace.id)]))
    #expect(heard.withLock { $0 } == workspace.id)   // before the reply
    #expect(try await waitFor(5) { try await now()?.worktreeId == workspace.id })
    let moved = try await now()
    #expect(moved?.status != .exited && moved?.pid == s.pid)   // the same process
    let branch: Worktree = try await c.call(
        "worktree.create", .obj(["repoId": .string(repo.id), "branch": "elsewhere"]), as: Worktree.self)
    await #expect(throws: RPCError.self) {
        try await c.call("session.move", .obj(["id": .string(s.id), "worktreeId": .string(branch.id)]))
    }
    #expect(try await now()?.worktreeId == workspace.id)
}

/// A save that read the record just before a move, and is announced only now, doesn't put the session back on its old
/// screen: the move is heard after it. It was heard before it, and the row went back for a moment.
@Test func aMoveIsHeardAfterASaveThatReadTheOldScreen() async throws {
    let (d, c, _, repo) = try await world()
    defer { d.stop() }
    let workspace = try await c.call(WorkspaceCreate(repoId: repo.id))
    let first = try #require(try await c.call(WorktreeList(repoId: repo.id)).first { $0.id != workspace.id })
    let s = try await c.call(SessionCreate(worktreeId: first.id, command: "sleep 60"))
    let ls = try #require(d.sessions.live[s.id])
    let heard = OSAllocatedUnfairLock(initialState: [String?]())
    c.onEvent = { e in if let e = e as? Session, e.id == s.id { heard.withLock { $0.append(e.worktreeId) } } }
    let gate = DispatchSemaphore(value: 0), sessions = d.sessions
    ls.inOrder {
        let old = ls.snapshot
        gate.wait()
        sessions.notify(old)
    }
    let move = Task { try await c.call(SessionMove(id: s.id, worktreeId: workspace.id)) }
    #expect(try await waitFor { ls.snapshot.worktreeId == workspace.id })
    // Time for a move that doesn't wait its turn to be heard.
    for _ in 0..<5 { _ = try await c.call(WorktreeList(repoId: repo.id)) }
    gate.signal()
    _ = try await move.value
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // every save so far is sent
    _ = try await c.call(WorktreeList(repoId: repo.id))   // and, before this reply, heard
    let screens = heard.withLock { $0 }
    let moved = try #require(screens.firstIndex(of: workspace.id), "heard before the reply")
    #expect(screens[moved...].allSatisfy { $0 == workspace.id })
}

/// A group with the name of a chat is a new group again once its last chat has moved out, since the name went along. It
/// keeps one that is its own, and one with a chat left keeps any.
@Test(
    arguments: [
        ("Fix the queue", ["Fix the queue"], 1, true), ("Fix the queue", ["Fix the queue", "Write the tests"], 2, true),
        ("Fix the queue", ["Fix the queue", "Write the tests"], 1, false), ("Mine", ["Fix the queue"], 1, false),
        ("", [""], 1, false)   // a branch's, called by it
    ] as [(String, [String], Int, Bool)])
func aGroupLeftByItsChatIsANewGroup(name: String, chats: [String], leave: Int, isNew: Bool) async throws {
    let (d, c, _, repo) = try await world()
    defer { d.stop() }
    let group = try await c.call(WorkspaceCreate(repoId: repo.id))
    let other = try await c.call(WorkspaceCreate(repoId: repo.id))
    _ = try await c.call(WorktreeNote(id: group.id, note: name))
    let made = try chats.map {
        try d.store.save(
            Session(
                worktreeId: group.id, cwd: repo.path, command: "claude", agent: "claude", status: .paused, title: $0))
    }
    for chat in made.prefix(leave) { _ = try await c.call(SessionMove(id: chat.id, worktreeId: other.id)) }
    let left = try #require(try await c.call(WorktreeList(repoId: repo.id)).first { $0.id == group.id })
    #expect(left.isUnnamed == isNew && (isNew || left.note == name))
}

/// New Chat on Branch asks for no name: the first prompt gives one to the group and the branch, in any language.
/// The branch takes the prefix set for branches.
@Test func theFirstPromptNamesAChatsGroupAndBranch() async throws {
    let (d, c, _, repo) = try await world()
    defer { d.stop() }
    let w: Worktree = try await c.call(
        "worktree.create", .obj(["repoId": .string(repo.id), "setup": false]), as: Worktree.self)
    #expect(w.isUnnamed && w.branch == "ws-2")
    _ = try await c.call(
        "session.create", .obj(["worktreeId": .string(w.id), "command": "sleep 60", "prompt": "почини вход"]),
        as: Session.self)
    func now(_ id: String) async throws -> Worktree? {
        try await c.call("worktree.list", .obj(["repoId": .string(repo.id)]), as: [Worktree].self).first { $0.id == id }
    }
    #expect(try await waitFor { try await now(w.id)?.branch == "pocini-vhod" })
    let named = try await now(w.id)
    #expect(named?.note == "Почини вход" && named?.path == w.path)
    #expect(
        Git.branchExists(repo.path, "pocini-vhod", remotes: .none)
            && !Git.branchExists(repo.path, "ws-2", remotes: .none))
    _ = try await c.call("settings.set", .obj(["key": "git.branchPrefix", "value": "me/"]))
    let prefixed: Worktree = try await c.call(
        "worktree.create", .obj(["repoId": .string(repo.id), "setup": false]), as: Worktree.self)
    _ = try await c.call(
        "session.create", .obj(["worktreeId": .string(prefixed.id), "command": "sleep 60", "prompt": "fix login"]))
    #expect(try await waitFor { try await now(prefixed.id)?.branch == "me/fix-login" })
}

@Test func aBranchNameComesOutInLatinLetters() {
    #expect(Naming.slug("Add a dark-mode toggle to Settings!") == "add-dark-mode-toggle-settings")
    #expect(Naming.slug("исправь объект в логине") == "isprav-obekt-v-logine")
    #expect(Naming.slug("修复登录") == "xiu-fu-deng-lu")
    #expect(Naming.slug("🎉🎉") == "")
}
