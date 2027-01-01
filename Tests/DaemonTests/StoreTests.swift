import Core
import Foundation
import GRDB
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

@Test func storeRoundTrip() throws {
    let s = try Store()
    let r = try s.save(Repo(name: "demo", path: "/tmp/demo"))
    let w = Worktree(repoId: r.id, branch: "feat", path: "/tmp/w", note: "hi")
    try s.save(w)
    #expect(try s.repos() == [r])
    #expect(try s.worktree(w.id)?.note == "hi")
    try s.delete(r)
    #expect(try s.worktrees().isEmpty)   // cascade
}

/// Each field of a session is stored but why its request to the model fails, which is over before anyone reads it back.
@Test func aSessionIsStoredWithoutItsFailingRequest() throws {
    let s = try Store()
    var session = Session(
        cwd: "/", command: "claude", agent: Session.claudeAgent, status: .working,
        createdAt: Date(timeIntervalSince1970: 0))   // stored to the millisecond
    (session.title, session.summary, session.plan) = ("Queue", "Reads", SessionPlan([.init("Read it", .now)]))
    session.failing = .init(why: "Overloaded", times: 3, again: Date())
    let saved = try s.save(session)
    #expect(saved.failing == session.failing)   // whoever hears of the change
    session.failing = nil
    session.revision = saved.revision
    #expect(try s.session(session.id) == session)
}

/// Sessions are looked up by workspace and by who started them, through an index: not every session read on an
/// agent's call or a workspace's close.
@Test func sessionsAreFoundByWorkspaceAndParentThroughAnIndex() throws {
    let s = try Store()
    for column in ["worktreeId", "parent"] {
        let plan = try s.db.read { db in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN SELECT * FROM session WHERE \(column) = 'x'").map {
                $0["detail"] as String? ?? ""
            }
        }
        #expect(plan.contains { $0.contains("USING INDEX session_\(column)") }, "\(column): \(plan)")
    }
}

/// Each write gives a record the next revision, however it's written: of two copies, the newer is the one with the higher.
@Test func eachWriteGivesARecordTheNextRevision() throws {
    let s = try Store()
    let r = try s.save(Repo(name: "demo", path: "/tmp/demo"))
    #expect(r.revision == 1)
    #expect(try s.update(Repo.self, r.id) { $0.name = "d" }?.revision == 2)
    var old = r
    old.name = "x"
    #expect(try s.update(old).revision == 3)   // a copy read earlier comes out newer than what was there
    #expect(try s.repo(r.id)?.revision == 3)
}

/// A change that leaves a record as it was (a branch followed to where it is) writes nothing and tells no one.
@Test func aChangeThatChangesNothingIsntOne() throws {
    let s = try Store()
    let r = try s.save(Repo(name: "demo", path: "/tmp/demo"))
    let w = try s.save(Worktree(repoId: r.id, branch: "b", path: "/p"))
    let told = OSAllocatedUnfairLock(initialState: 0)
    s.changed.withLock { $0.tell = { _ in told.withLock { $0 += 1 } } }
    #expect(try s.update(Worktree.self, w.id) { $0.branch = "b" }?.revision == w.revision)
    #expect(try s.worktree(w.id)?.revision == w.revision && told.withLock { $0 } == 0)
    #expect(try s.update(Worktree.self, w.id) { $0.branch = "c" }?.revision == (w.revision ?? 0) + 1)
    #expect(told.withLock { $0 } == 1)
}

/// Two changes to one workspace at once (a rename and a PR link) both stay: neither saves back a copy read before the other.
@Test func workspaceChangesAtTheSameTimeAllStay() async throws {
    let s = try Store()
    let r = Repo(name: "demo", path: "/tmp/demo")
    try s.save(r)
    let w = Worktree(repoId: r.id, branch: "b", path: "/p")
    try s.save(w)
    await withTaskGroup(of: Void.self) { g in
        for i in 0..<200 {
            g.addTask {
                _ = try? s.update(Worktree.self, w.id) {
                    if i.isMultiple(of: 2) { $0.note += "n" } else { $0.prURL += "u" }
                }
            }
        }
    }
    let after = try #require(try s.worktree(w.id))
    #expect(after.note.count == 100 && after.prURL.count == 100)
}

/// A workspace's review comments go with it, also when its whole project is removed.
@Test func commentsGoWithTheirWorkspace() throws {
    let s = try Store()
    let r = Repo(name: "demo", path: "/tmp/demo")
    try s.save(r)
    let w = Worktree(repoId: r.id, branch: "b", path: "/p")
    try s.save(w)
    try s.save(DiffComment(worktreeId: w.id, file: "a", startLine: 1, endLine: 1, quote: "", text: "fix"))
    #expect(try s.comments(worktree: w.id).count == 1)
    try s.delete(r)   // cascades to the workspace
    #expect(try s.comments(worktree: w.id).isEmpty)
}

/// Changes are told in the order they were committed: the last one told is what the database holds. Told after the
/// write, unordered, two writers could pass each other in between and leave the app with the older record.
@Test func changesAreToldInTheOrderTheyWereCommitted() throws {
    let s = try Store()
    let r = Repo(name: "demo", path: "/tmp/demo")
    try s.save(r)
    let w = Worktree(repoId: r.id, branch: "b", path: "/p")
    try s.save(w)
    let committed = OSAllocatedUnfairLock<[String]>(initialState: []),
        told = OSAllocatedUnfairLock<[String]>(initialState: [])
    // A teller takes a while (the daemon's encodes and queues an event per client): a later one can't overtake.
    s.changed.withLock {
        $0.tell = { c in
            if case .worktree(let x) = c {
                usleep(.random(in: 0...1000))
                told.withLock { $0.append(x.note) }
            }
        }
    }
    let all = DispatchGroup()
    for t in 0..<8 {
        all.enter()
        Thread.detachNewThread {
            for i in 0..<50 {
                _ = try? s.update(Worktree.self, w.id) {
                    $0.note = "\(t).\(i)"
                    committed.withLock { $0.append("\(t).\(i)") }
                }
            }
            all.leave()
        }
    }
    all.wait()
    let (a, b) = (told.withLock { $0 }, committed.withLock { $0 })
    let first = a.indices.first { $0 >= b.count || a[$0] != b[$0] }   // not a diff of 400 lines
    #expect(a.count == b.count && first == nil, "told out of order from #\(first ?? -1)")
}

/// Thousands of changes told, as a daemon tells over a day of status changes: the listener stays as it was set. Held by
/// the lock as a bare function, each read wrapped it once more (in a debug build), and 3200 overflowed the stack.
@Test func aListenerToldThousandsOfChangesStaysOneCall() throws {
    let s = try Store()
    let r = Repo(name: "demo", path: "/tmp/demo")
    try s.save(r)
    let w = Worktree(repoId: r.id, branch: "b", path: "/p")
    try s.save(w)
    s.changed.withLock { $0.tell = { _ in } }
    for i in 0..<4000 { _ = try s.update(Worktree.self, w.id) { $0.note = "\(i)" } }
}

/// A read doesn't wait for a write in progress (a status change's fsync on a busy disk): reads come from connection
/// reader threads and the cooperative pool, and used to queue behind every write.
@Test func aReadDoesntWaitForAWrite() throws {
    let dir = tmp().appendingPathComponent("store-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let s = try Store(path: dir.appendingPathComponent("kelp.sqlite").path)
    _ = try s.save(Repo(name: "demo", path: "/tmp/demo"))
    let inWrite = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        try? s.db.write { _ in
            inWrite.signal()
            release.wait()
        }
    }
    inWrite.wait()
    let read = DispatchSemaphore(value: 0)
    Thread.detachNewThread { if (try? s.repos().count) == 1 { read.signal() } }
    #expect(read.wait(timeout: .now() + 2 * testSlowness) == .success)
    release.signal()
}

/// The chats there were before Kelp noted who wrote in them never close by themselves. One that ended has nothing to
/// close, and a new one isn't marked.
@Test func theChatsBeforeTheUpdateStay() throws {
    let path = tmp().appendingPathComponent("kelp.db").path
    let all = [AgentStatus.done, .paused, .working, .exited].map { Session(cwd: "/", command: "claude", status: $0) }
    do {
        let s = try Store(path: path)
        for chat in all { try s.save(chat) }
        // As it was before: without the two columns, and without the note that they were added.
        try s.db.write { db in
            try db.execute(
                sql: """
                    ALTER TABLE session DROP COLUMN landed; ALTER TABLE session DROP COLUMN userWrote;
                    DELETE FROM grdb_migrations WHERE identifier = 'session.landed'
                    """)
        }
    }
    let s = try Store(path: path)
    #expect(try all.map { try s.session($0.id)?.userWrote } == [true, true, true, nil])
    let new = try s.save(Session(cwd: "/", command: "claude", status: .done))
    #expect(try s.session(new.id)?.userWrote == nil)
}

/// What the daemon decides by and keeps for itself is copied out of the app's state once, where any `state.set` could
/// write it: the trust as it was, the port forwardings from the JSON string they were kept in. The old rows stay for an
/// older daemon on the same store, and a stale one there doesn't win over the daemon's own.
@Test func theDaemonsOwnStateMovesOutOfTheAppsOnce() throws {
    let path = tmp().appendingPathComponent("kelp.db").path
    do {
        let old = try DatabaseQueue(path: path)
        try Store.migrator.migrate(old, upTo: "database.productionByHand")
        let forwards =
            #"[{"host":"box","target":"localhost:1","here":1,"worktree":"w","manual":true,"seen":false,"misses":0}]"#
        let rows = [
            ("lsp.trusted", #"["/p"]"#), ("extensions.trusted", #"{"x":"d"}"#),
            ("ports.forwards", String(decoding: try JSONEncoder().encode(forwards), as: UTF8.self)),
            ("sidebar.order", #"["a"]"#)
        ]
        try old.write { db in
            for (key, value) in rows {
                try db.execute(sql: "INSERT INTO uiState (key, value) VALUES (?, ?)", arguments: [key, value])
            }
        }
    }
    let s = try Store(path: path)
    #expect(try s.daemonState(LSPOpen.trustKey, as: [String].self) == ["/p"])
    #expect(try s.daemonState(ExtensionFiles.extensionTrustKey, as: [String: String].self) == ["x": "d"])
    #expect(try s.daemonState("ports.forwards", as: [Forwards.Record].self)?.map(\.here) == [1])
    #expect(
        try s.uiState(prefix: "").keys.sorted() == [
            "extensions.trusted", "lsp.trusted", "ports.forwards", "sidebar.order"
        ])
    // An older daemon's write after the copy: stale; and trust taken back since leaves none, not the old row.
    try s.setUIState(LSPOpen.trustKey, .array([.string("/stale")]))
    try s.setDaemonState(ExtensionFiles.extensionTrustKey, nil as JSONValue?)
    let ui = UIStore(store: s, clients: Clients())
    let all = try StateGet(prefix: "").handle(ui)
    #expect(all[LSPOpen.trustKey] == .array([.string("/p")]) && all[ExtensionFiles.extensionTrustKey] == nil)
    #expect(all["sidebar.order"] == .array([.string("a")]))
    #expect(try StateGet(key: LSPOpen.trustKey).handle(ui) == .array([.string("/p")]))
    #expect(try StateGet(key: ExtensionFiles.extensionTrustKey).handle(ui) == .null)
    // and the window's writes of trust go only to the daemon's table
    _ = try StateSet(key: LSPOpen.trustKey, value: .array([.string("/q")])).handle(ui)
    #expect(try s.uiState(prefix: LSPOpen.trustKey)[LSPOpen.trustKey] == .array([.string("/stale")]))
    #expect(try s.daemonState(LSPOpen.trustKey, as: [String].self) == ["/q"])
}

/// A routine's old run whose tab is open stays, though a hidden tab lets go of its terminal: the saved layouts say.
@Test func aTabInALayoutIsFoundByItsSession() throws {
    let s = try Store()
    let tabs: JSONValue = .object([
        "groups": .object(["g": .object(["tabs": .array([.object(["uri": .string("session:abc")])])])])
    ])
    try s.setUIState("layout/w1", tabs)
    #expect(try s.inALayout("session:abc"))
    #expect(try !s.inALayout("session:ab"))   // a whole id, not its start
    try s.setUIState("sidebar.order", .array([.string("session:zzz")]))
    #expect(try !s.inALayout("session:zzz"))   // only a layout's tabs
}

/// A write waits out another connection's short lock on the file instead of failing with "database is locked".
@Test func aWriteWaitsForAnothersLock() throws {
    let path = tmp().appendingPathComponent("kelp.db").path
    let store = try Store(path: path), other = try DatabaseQueue(path: path)
    let ended = DispatchSemaphore(value: 0), saved = OSAllocatedUnfairLock<Repo?>(initialState: nil)
    var early = DispatchTimeoutResult.timedOut
    try other.inTransaction(.immediate) { _ in
        Thread.detachNewThread {
            let repo = try? store.save(Repo(name: "demo", path: "/tmp/demo"))
            saved.withLock { $0 = repo }
            ended.signal()
        }
        early = ended.wait(timeout: .now() + 0.3)
        return .commit
    }
    try #require(early == .timedOut)   // neither saved nor failed while the lock was held
    ended.wait()
    let repo = try #require(saved.withLock { $0 })
    #expect(try store.repos() == [repo])
}
