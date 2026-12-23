import Agents
import Core
import Foundation
import GRDB
import TestSupport
import Testing
import os

@testable import Daemon

// Allow All in This Chat: what goes through without asking, what still asks, what ends it, and what the chat's mark is
// told of its work.

private let bot = AgentManifest(id: "bot", name: "Bot", command: "/bin/sh", args: ["-c", "cat"])

/// A workspace with `shop` (three pending orders, one user) and a running agent.
private struct Shop {
    let w: World, wt: Worktree, path: String, agent: Session
    var dbs: Databases { w.d.workspaces.databases }

    init() async throws {
        w = try await world(agents: [bot])
        wt = try await firstWorkspace(w)
        let dir = (wt.path as NSString).appendingPathComponent("db")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        path = (dir as NSString).appendingPathComponent("shop.sqlite3")
        let queue = try DatabaseQueue(path: path)
        try await queue.write { db in
            try db.execute(sql: "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
            try db.execute(sql: "CREATE TABLE orders (id INTEGER PRIMARY KEY, status TEXT)")
            try db.execute(sql: "INSERT INTO users VALUES (1, 'ann')")
            try db.execute(sql: "INSERT INTO orders VALUES (1, 'pending'), (2, 'pending'), (3, 'pending')")
        }
        try queue.close()
        agent = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "bot"))
    }

    func run(_ sql: String, by origin: String? = nil) -> Task<QueryResult, Error> {
        let (dbs, query) = (dbs, DatabaseQuery(worktreeId: wt.id, database: "shop", sql: sql))
        let origin = origin ?? agent.id
        return Task { try await dbs.query(query, origin: origin) }
    }
    func asking() async throws -> [DatabaseRun] {
        try await w.c.call(DatabaseActivity(worktreeId: wt.id)).runs.filter { $0.state == .asks }
    }
    /// The one run that asks, once it does.
    func asked() async throws -> DatabaseRun {
        #expect(try await waitFor { try await !asking().isEmpty })
        return try #require(try await asking().first)
    }
    func count(_ sql: String) throws -> Int {
        try DatabaseQueue(path: path).read { try Int.fetchOne($0, sql: sql) ?? -1 }
    }
    func allowAll(_ run: String?) async throws -> Bool {
        try await w.c.call(DatabaseAllowAll(session: agent.id, on: true, run: run))
    }
    var known: AgentDatabases? { dbs.agents.event.agents.first { $0.session == agent.id } }
    func status() async throws -> AgentStatus? {
        try await w.c.call("session.list", as: [Session].self).first { $0.id == agent.id }?.status
    }
}

/// The button allows the change it was shown with and the others that wait, and the chat's next changes run without a
/// question. One that can empty a table still asks, and so does another chat. Ask Again ends it.
@Test func allowAllLetsAChatsChangesThroughUntilAskAgain() async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    let first = shop.run("UPDATE orders SET status = 'paid' WHERE id = 1")
    let shown = try await shop.asked()
    #expect(shown.alwaysAsks == nil)
    let second = shop.run("UPDATE orders SET status = 'paid' WHERE id = 2")
    // One tried at a time: a change whose trial finds the file locked for 5 s has no count, so it would ask even after
    // Allow All, and nobody answers it here.
    try #require(try await waitFor { try await shop.asking().count == 2 })
    try #require(try await shop.asking().allSatisfy { $0.alwaysAsks == nil })
    let drop = shop.run("DROP TABLE users")
    try #require(try await waitFor { try await shop.asking().count == 3 })
    #expect(try await !shop.allowAll("gone"))   // the change it was shown with no longer waits: nothing is allowed
    #expect(shop.known?.allowsAll == false)

    #expect(try await shop.allowAll(shown.id))
    #expect(try await first.value.changed == 1)
    #expect(try await second.value.changed == 1)
    #expect(try await shop.run("UPDATE orders SET status = 'paid' WHERE id = 3").value.changed == 1)
    #expect(
        try await shop.run("INSERT INTO users VALUES (2, 'bob'); DELETE FROM orders WHERE id = 3").value.changed == 2)
    let left = try await shop.asking()
    #expect(left.map(\.sql) == ["DROP TABLE users"] && left.first?.alwaysAsks == true)
    #expect(try await shop.w.c.call(SessionChoose(id: shop.agent.id, answer: "deny", run: left.first?.id)))
    await #expect(throws: RPCError.self) { try await drop.value }
    #expect(try shop.count("SELECT count(*) FROM users") == 2)

    let other = try await shop.w.c.call(SessionCreate(worktreeId: shop.wt.id, agent: "bot"))
    let theirs = shop.run("UPDATE users SET name = 'x' WHERE id = 1", by: other.id)
    #expect(try await shop.asked().session == other.id)
    #expect(try await shop.w.c.call(SessionChoose(id: other.id, answer: "allow")))
    _ = try await theirs.value

    #expect(try await shop.w.c.call(DatabaseAllowAll(session: shop.agent.id, on: false)))
    let again = shop.run("UPDATE orders SET status = 'open' WHERE id = 1")
    #expect(try await shop.asked().session == shop.agent.id)
    #expect(try await shop.w.c.call(SessionChoose(id: shop.agent.id, answer: "allow")))
    _ = try await again.value
}

/// Allow All pressed after a change was found to ask and before its question stood lets it through too: it used to ask
/// on, and with nobody looking it ran out of time. One that asks even so is still asked.
@Test(.timeLimit(minutes: 1), arguments: [false, true])
func allowAllReachesAChangeAboutToAsk(always: Bool) async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    shop.dbs.agents.allow(shop.agent.id, true)
    let query = DatabaseQuery(worktreeId: shop.wt.id, database: "shop", sql: "UPDATE orders SET status = 'paid'")
    let ls = try #require(shop.w.d.sessions.existing(shop.agent.id))
    let ended = OSAllocatedUnfairLock(initialState: false)
    let asking = Task {
        defer { ended.withLock { $0 = true } }
        var run = DatabaseRun(
            id: "r", database: "shop", sql: query.sql, session: shop.agent.id, at: Date(), state: .done,
            alwaysAsks: always ? true : nil)
        return await shop.dbs.answered(query, &run, ls, ("Allow it?", nil), asker: nil)
    }
    if always {
        #expect(try await shop.asked().id == "r")
        // Listed, it can be answered at once.
        #expect(try await shop.w.c.call(SessionChoose(id: shop.agent.id, answer: "deny", run: "r")))
    }
    #expect(try await waitFor { ended.withLock { $0 } })
    shop.w.d.sessions.permissions.endKelpQuestions(shop.agent.id)   // one still asked would wait ten minutes
    #expect(await asking.value == !always)
}

/// It opens no database that is closed to agents.
@Test func allowAllDoesntOpenAReadOnlyDatabase() async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    shop.dbs.agents.allow(shop.agent.id, true)
    var info = try #require(try await shop.w.c.call(DatabaseList(worktreeId: shop.wt.id)).first)
    info.access = .read
    _ = try await shop.w.c.call(DatabaseSave(worktreeId: shop.wt.id, database: info))
    await expectRefusal(says: "read-only for agents") {
        try await shop.run("UPDATE orders SET status = 'paid' WHERE id = 1").value
    }
    #expect(try shop.count("SELECT count(*) FROM orders WHERE status = 'paid'") == 0)
}

/// It ends with the chat.
@Test func allowAllEndsWithTheChat() async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    shop.dbs.agents.allow(shop.agent.id, true)
    var closed = shop.agent
    closed.status = .done
    shop.dbs.agents.heard(closed, closed: false)
    #expect(shop.known?.allowsAll == true)   // between turns it holds
    _ = try await shop.w.c.call(SessionKill(id: shop.agent.id))
    #expect(try await waitFor { shop.known == nil })
}

/// An agent may not press it, for itself or for another chat.
@Test func anAgentMayNotAllowAll() async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    let press = DatabaseAllowAll(session: shop.agent.id, on: true, run: "r")
    for caller in [Caller.session(shop.agent.id), .typedAgent(shop.agent.id), .kelpd, .unknown, .detached] {
        await expectRefusal { try shop.w.d.allow(press, conn: 0, caller: caller) }
    }
    try shop.w.d.allow(press, conn: 0, caller: .user)
}

/// What the chat's mark and card are told: how much it read and changed this turn and its last steps, newest first.
/// The user's own statements aren't the agent's. The turn's end clears it.
@Test func aChatsWorkIsCountedForItsTurn() async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    // In a turn, as an agent's work is: the record of a chat between turns, saved at any time, clears what it did.
    _ = try await shop.w.c.call(SessionHook(id: shop.agent.id, event: "working"))
    try #require(try await waitFor { try await shop.status() == .working })
    shop.dbs.agents.allow(shop.agent.id, true)
    _ = try await shop.run("SELECT * FROM orders").value
    _ = try await shop.run("SELECT * FROM users").value
    _ = try await shop.run("UPDATE orders SET status = 'paid' WHERE id < 3").value
    _ = try await shop.dbs.query(
        DatabaseQuery(worktreeId: shop.wt.id, database: "shop", sql: "SELECT 1"), origin: nil)
    let place = try #require(shop.known?.places.first)
    #expect((place.database, place.reads, place.changes, place.running) == ("shop", 2, 1, 0))
    #expect(place.steps.map(\.kind) == [.changes, .reads, .reads])
    #expect(place.steps.map(\.table) == ["orders", "users", "orders"])
    #expect(place.steps.map(\.rows) == [2, 1, 3])
    shop.dbs.agents.allow(shop.agent.id, false)
    #expect(shop.known?.places.count == 1)   // the turn goes on
    var done = shop.agent
    done.status = .done
    shop.dbs.agents.heard(done, closed: false)
    #expect(shop.known == nil)
}

/// Nothing runs while the user is asked, so the mark isn't lit for as long as the question stands.
@Test func anAskedChangeIsntRunning() async throws {
    let shop = try await Shop()
    defer { shop.w.d.stop() }
    // In a turn: the record of a chat between turns, saved at any time, clears what it did.
    _ = try await shop.w.c.call(SessionHook(id: shop.agent.id, event: "working"))
    try #require(try await waitFor { try await shop.status() == .working })
    let change = shop.run("UPDATE orders SET status = 'paid' WHERE id = 1")
    _ = try await shop.asked()
    #expect(try await waitFor { shop.known?.places.first?.running == 0 })
    #expect(try await shop.w.c.call(SessionChoose(id: shop.agent.id, answer: "allow")))
    _ = try await change.value
    #expect(shop.known?.places.first?.running == 0)
}

/// What asks even after Allow All, told from the text in every way the engine may read it.
@Test func whatCanEmptyATableAlwaysAsks() {
    let rows: [(String, DatabaseInfo.Engine, Int?, Bool)] = [
        ("INSERT INTO orders VALUES (1)", .postgres, 1, false),
        ("UPDATE orders SET status = 'paid' WHERE id = 1", .postgres, 1, false),
        ("DELETE FROM orders WHERE id IN (SELECT id FROM old)", .sqlite, 1, false),
        ("DELETE FROM orders ORDER BY id LIMIT 1", .mysql, 1, false),
        ("REPLACE INTO orders VALUES (1)", .mysql, 2, false),
        ("UPDATE orders SET status = 'paid' WHERE id = 1", .postgres, nil, true),   // not tried, or not counted
        ("UPDATE orders SET status = 'paid'", .postgres, 3, true),
        ("DELETE FROM orders", .sqlite, 3, true),
        ("DELETE FROM orders -- WHERE id = 1", .postgres, 3, true),
        ("DELETE FROM orders # WHERE id = 1", .mysql, 3, true),
        ("UPDATE orders SET note = ' WHERE '", .postgres, 3, true),
        (#"UPDATE orders SET note = '\' WHERE '"#, .mysql, 3, true),
        ("UPDATE orders SET note = $$ WHERE $$", .postgres, 3, true),
        (#"UPDATE orders SET "where" = 1"#, .postgres, 3, true),
        ("UPDATE orders SET total = (SELECT max(t) FROM prices WHERE id = 1)", .postgres, 3, true),
        ("INSERT INTO log WITH gone AS (DELETE FROM orders RETURNING *) SELECT 1", .postgres, 1, true),
        ("WITH gone AS (DELETE FROM orders RETURNING *) SELECT 1", .postgres, 1, true),
        ("MERGE INTO orders USING old ON true WHEN MATCHED THEN DELETE", .postgres, 3, true),
        ("DROP TABLE orders", .postgres, 0, true),
        ("TRUNCATE orders", .postgres, 0, true),
        ("ALTER TABLE orders DROP COLUMN note", .postgres, 0, true),
        ("CREATE TABLE t (a int)", .postgres, 0, true),
        ("SELECT purge()", .postgres, 1, true)
    ]
    for (sql, engine, changed, asks) in rows {
        #expect(SQLText.alwaysAsks(sql, engine, changed: changed) == asks, "\(sql)")
    }
}

@Test func aReadsTableIsTheFirstOneItNames() {
    let rows: [(String, String?)] = [
        ("SELECT * FROM orders WHERE id = 1", "orders"),
        ("select count(*) from public.\"Order Items\" i", "public.Order Items"),
        ("SELECT extract(year FROM at) FROM carts", "carts"),
        ("WITH a AS (SELECT * FROM orders) SELECT * FROM a", "orders"),
        ("SELECT * FROM (SELECT * FROM orders) o", "orders"),
        ("SELECT 1 -- FROM orders", nil)
    ]
    for (sql, table) in rows { #expect(SQLText.readTable(sql, .postgres) == table, "\(sql)") }
}
