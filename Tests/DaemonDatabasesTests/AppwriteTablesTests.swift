import Agents
import Core
import CoreDatabases
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Appwrite's tables made and dropped by Kelp's narrow SQL: how it is read, and what is sent.

@Test(
    arguments: [
        (
            "create table codes (title varchar(120) not null, kind enum('a', 'b') default 'a', tags string(40)[], note text)",
            .createTable(
                "codes",
                [
                    .init(name: "title", type: "string", size: 120, required: true),
                    .init(name: "kind", type: "enum", elements: ["a", "b"], preset: .text("a")),
                    .init(name: "tags", type: "string", size: 40, array: true),
                    .init(name: "note", type: "string", size: 1_000_000)
                ])
        ),
        ("ALTER TABLE codes ADD COLUMN hits int DEFAULT 0", .addColumn("codes", hits)),
        ("ALTER TABLE codes ADD hits bigint NULL DEFAULT 0;", .addColumn("codes", hits)),
        (#"ALTER TABLE codes DROP COLUMN "hits""#, .dropColumn("codes", "hits")),
        (
            "CREATE INDEX recent ON codes (hits DESC, $createdAt)",
            .createIndex(
                .init(
                    name: "recent", table: "codes", type: "key", columns: ["hits", "$createdAt"],
                    orders: ["DESC", "ASC"]))
        ),
        (
            "CREATE UNIQUE INDEX one ON codes (title)",
            .createIndex(.init(name: "one", table: "codes", type: "unique", columns: ["title"], orders: ["ASC"]))
        ),
        ("DROP TABLE codes", .dropTable("codes")), ("DROP INDEX one ON codes", .dropIndex("codes", "one")),
        // Refused before the user is asked: what Appwrite can't make
        ("CREATE TABLE codes ($id varchar(36) NOT NULL)", nil), ("CREATE TABLE codes (title varchar)", nil),
        ("CREATE TABLE codes (data jsonb)", nil), ("CREATE TABLE codes ()", nil), ("DROP INDEX one", nil),
        ("CREATE TABLE codes (hits int NOT NULL DEFAULT 0)", nil), ("CREATE TABLE codes (tags url[] DEFAULT 'x')", nil),
        ("DROP TABLE codes, rows", nil), ("CREATE VIEW v AS SELECT * FROM codes", nil)
    ] as [(String, AppwriteSQL.Change?)])
func aStatementAboutATableIsRead(sql: String, change: AppwriteSQL.Change?) throws {
    guard let change else {
        #expect(throws: DatabaseFailure.self) { try AppwriteSQL.parse(sql) }
        return
    }
    #expect(try AppwriteSQL.parse(sql) == .change(change))
}

private let hits = AppwriteSQL.Column(name: "hits", type: "integer", preset: .number("0"))

/// Stands in for Appwrite: it keeps one table's columns and indexes, and makes each only by the second time it's asked
/// about, as the server's worker does after the answer.
private final class StandIn: @unchecked Sendable {
    let host = "appwrite-\(UUID().uuidString.lowercased()).test"
    private let lock = NSLock()
    private var parts: [(what: String, key: String, status: String)] = []
    private let failing: String?, refusing: String?

    /// `failing` is the column that can't be made, `refusing` the one turned down at once.
    init(failing: String? = nil, refusing: String? = nil) {
        self.failing = failing
        self.refusing = refusing
        StubURL.serve(host) { [self] sent in lock.withLock { answer(sent) } }
    }

    var database: DatabaseInfo {
        DatabaseInfo(
            name: "aw", engine: .appwrite, host: "https://\(host)", database: "qr_dev", user: "shop", access: .ask)
    }
    var wire: AppwriteWire { AppwriteWire(connection: DatabaseConnection(database: database, password: "key")) }
    /// What was sent, without the questions about how far it is.
    var changes: [String] {
        StubURL.sent(host).filter { $0.method != "GET" }.map {
            "\($0.method) \($0.path.replacingOccurrences(of: "/v1/tablesdb/qr_dev/tables", with: ""))"
        }
    }
    func body(_ path: String) throws -> NSDictionary? {
        let sent = StubURL.sent(host).first { $0.method == "POST" && $0.path.hasSuffix(path) }
        return try sent.flatMap { try JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? NSDictionary }
    }

    private func answer(_ sent: StubURL.Sent) -> (Int, String) {
        let path = sent.path.split(separator: "/").map(String.init)
        switch sent.method {
        case "POST":
            let key = sent.body.firstMatch(of: /"key":"(\w+)"/).map { String($0.output.1) } ?? ""
            if key == refusing, !key.isEmpty { return (400, #"{"message":"Invalid size"}"#) }
            if !key.isEmpty { parts.append((path.contains("indexes") ? "indexes" : "columns", key, "processing")) }
            return (202, "{}")
        case "DELETE":
            if let at = parts.firstIndex(where: { $0.key == path.last }) { parts[at].status = "deleting" }
            return (204, "")
        default:
            func said(_ what: String) -> String {
                parts.filter { $0.what == what }.map {
                    #"{"key":"\#($0.key)","type":"string","status":"\#($0.status)","error":"Row size"}"#
                }.joined(separator: ",")
            }
            defer {
                parts.removeAll { $0.status == "deleting" }
                for at in parts.indices { parts[at].status = parts[at].key == failing ? "failed" : "available" }
            }
            return (200, #"{"$id":"codes","columns":[\#(said("columns"))],"indexes":[\#(said("indexes"))]}"#)
        }
    }
}

/// A table is made with its columns, then an index on them, each waited for: the server refuses rows and indexes on a
/// column it is still making.
@Test func aTableIsMadeOnAppwrite() async throws {
    let server = StandIn()
    // As a read it is told apart as a change, which is what makes kelpd ask the user about it
    await #expect(throws: DatabaseFailure.change) { _ = try await server.wire.read("DROP TABLE codes", timeout: 1) }
    #expect(server.changes.isEmpty)
    let made = try await server.wire.write(
        "CREATE TABLE codes (title varchar(120) NOT NULL, rate double DEFAULT 1.5, kind enum('a', 'b'))", allowed: nil)
    #expect(made.changed == 0)
    let asked = StubURL.sent(server.host).filter { $0.method == "GET" }.count
    #expect(asked == 2)   // processing, then available
    _ = try await server.wire.write("CREATE INDEX by_title ON codes (title)", allowed: nil)
    _ = try await server.wire.write("ALTER TABLE codes DROP COLUMN rate", allowed: nil)
    _ = try await server.wire.write("DROP INDEX by_title ON codes", allowed: nil)
    _ = try await server.wire.write("DROP TABLE codes", allowed: nil)
    #expect(
        server.changes == [
            "POST ", "POST /codes/columns/string", "POST /codes/columns/float", "POST /codes/columns/enum",
            "POST /codes/indexes", "DELETE /codes/columns/rate", "DELETE /codes/indexes/by_title", "DELETE /codes"
        ])
    #expect(try server.body("/tables") == ["tableId": "codes", "name": "codes"])
    #expect(try server.body("/string") == ["key": "title", "size": 120, "required": true, "array": false])
    #expect(try server.body("/float") == ["key": "rate", "default": 1.5, "required": false, "array": false])
    #expect(try server.body("/enum") == ["key": "kind", "elements": ["a", "b"], "required": false, "array": false])
    #expect(
        try server.body("/indexes") == ["key": "by_title", "type": "key", "columns": ["title"], "orders": ["ASC"]])
}

/// What was made in part is dropped again, and the error is the server's. A column turned down at once is not dropped:
/// it may be one that was there before.
@Test(
    arguments: [
        ("CREATE TABLE codes (a int, b int)", "b", nil, "DELETE /codes", "Appwrite couldn't make b: Row size"),
        ("CREATE TABLE codes (a int, b int)", nil, "b", "DELETE /codes", "Invalid size"),
        ("ALTER TABLE codes ADD b int", "b", nil, "DELETE /codes/columns/b", "Appwrite couldn't make b: Row size"),
        ("ALTER TABLE codes ADD b int", nil, "b", "POST /codes/columns/integer", "Invalid size")
    ] as [(String, String?, String?, String, String)])
func aHalfMadeTableIsDropped(sql: String, failing: String?, refusing: String?, last: String, said: String) async {
    let server = StandIn(failing: failing, refusing: refusing)
    await #expect(throws: DatabaseFailure.failed(said)) { _ = try await server.wire.write(sql, allowed: nil) }
    #expect(server.changes.last == last)
}

/// An agent's CREATE TABLE is asked about, untried and whatever the chat was allowed, and made once the user allows it.
@Test func anAgentsTableIsAskedAboutThenMade() async throws {
    let server = StandIn()
    let w = try await world(agents: [AgentManifest(id: "bot", name: "Bot", command: "/bin/sh", args: ["-c", "cat"])])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), dbs = w.d.workspaces.databases
    _ = try await w.c.call(DatabaseSave(worktreeId: wt.id, database: server.database, password: "key"))
    let agent = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "bot"))
    let query = DatabaseQuery(worktreeId: wt.id, database: "aw", sql: "CREATE TABLE codes (title varchar(120))")
    let made = Task { try await dbs.query(query, origin: agent.id) }
    func asking() async throws -> DatabaseRun? {
        try await w.c.call(DatabaseActivity(worktreeId: wt.id)).runs.first { $0.state == .asks }
    }
    #expect(try await waitFor { try await asking() != nil })
    let asked = try #require(try await asking())
    #expect(asked.alwaysAsks == true && server.changes.isEmpty)
    #expect(dbs.result(wt.id, asked.id) == nil)   // so the card says it couldn't be tried first
    #expect(try await w.c.call(SessionChoose(id: agent.id, answer: "allow")))
    #expect(try await made.value.changed == 0)
    #expect(server.changes == ["POST ", "POST /codes/columns/string"])
}
