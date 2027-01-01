import Core
import CoreDatabases
import Foundation
import GRDB
import NIOCore
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// A server that stops answering (a network gone mid-read) doesn't hold a call past its time: the connection is
/// closed and the call says so; one that answers in time is answered.
@Test func aWireCallThatGetsNoAnswerEndsAtItsTime() async throws {
    let db = DatabaseInfo(name: "app", engine: .postgres, host: "db.example.com")
    let closed = OSAllocatedUnfairLock(initialState: false)
    let started = Date()
    do {
        _ = try await DatabaseWire.within(0.2, db, close: { closed.withLock { $0 = true } }) {
            try await Task.sleep(for: .seconds(60))
            return 1
        }
        Issue.record("answered")
    } catch let failure as DatabaseFailure {
        #expect(failure.message.contains("No answer from app"))
    }
    #expect(closed.withLock { $0 } && Date().timeIntervalSince(started) < 30)
    #expect(try await DatabaseWire.within(30, db, close: {}) { 7 } == 7)
}

/// A call that waited on the event loop before its `within`, as a connect does, is clean under ThreadSanitizer: NIO's
/// `get()` there was reported against `within`'s frame in 5 of 5 runs of this many calls. Without ThreadSanitizer it
/// only checks the answers.
@Test func aWaitBeforeAWireCallIsCleanUnderThreadSanitizer() async throws {
    let callers = (0..<8).map { caller in
        Task {
            var sum = 0
            for i in 0..<250 { sum += try await connectedCall(caller * 250 + i) }
            return sum
        }
    }
    var sum = 0
    for caller in callers { sum += try await caller.value }
    #expect(sum == (0..<2000).reduce(0, +))
}

/// As `PostgresWire.with`: a wait on the event loop (the connect), then the call within its time.
@inline(never) private func connectedCall(_ value: Int) async throws -> Int {
    let db = DatabaseInfo(name: "app", engine: .postgres, host: "db.example.com")
    let opened = try await loopAnswer(value).answer()
    return try await DatabaseWire.within(30, db, close: {}) { try await loopAnswer(opened).answer() }
}

/// `value`, answered on the event loop while the task may still be on its way to waiting for it.
private func loopAnswer(_ value: Int) -> EventLoopFuture<Int> {
    let loop = DatabaseWire.eventLoop, promise = loop.makePromise(of: Int.self)
    loop.execute { promise.succeed(value) }
    return promise.futureResult
}

/// What kelpd keeps of a result (and sends an agent) stays small whatever the cells hold: a long cell is cut, rows
/// past a megabyte are left out and it's marked cut (a larger --limit wouldn't give more), and the total still says how
/// many there were.
@Test func aKeptResultIsCutToItsSize() {
    let long = String(repeating: "é", count: 20_000)
    let wide = QueryResult(id: "r", columns: ["body"], rows: [[long], [nil]], total: 2, ms: 0)
    let cut = Databases.trimmed(wide)
    #expect(cut.rows.count == 2 && cut.rows[1] == [nil] && cut.total == 2 && cut.cut == nil)
    #expect(cut.rows[0][0]?.hasSuffix("…") == true && (cut.rows[0][0]?.utf8.count ?? 0) <= Databases.keptCell + 3)
    let many = QueryResult(
        id: "r", columns: ["body"], rows: Array(repeating: [String(repeating: "x", count: 10_000)], count: 1000),
        total: 5000, ms: 0)
    let kept = Databases.trimmed(many)
    #expect(kept.rows.count == Databases.keptBytes / 10_000 && kept.total == 5000 && kept.cut == true)
}

/// A change to a SQLite file stops at its time as a read does, and is undone: the tab isn't told it failed while it
/// lands later.
@Test func aSQLiteChangeStopsAtItsTimeAndIsUndone() throws {
    let path = tmp().path + "/kelp-slow-\(UUID().uuidString).sqlite"
    let queue = try SQLiteRun.open(path, readOnly: false)
    #expect(throws: DatabaseFailure.failed("It took more than 0 s.")) {
        try SQLiteRun.stopped(queue, after: 0.3) {
            try queue.inDatabase { db in
                try db.execute(
                    sql: "CREATE TABLE big AS WITH RECURSIVE r(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM r) "
                        + "SELECT x FROM r")
            }
        }
    }
    #expect(try queue.read { try $0.tableExists("big") } == false)
}

/// An Appwrite answer past the limit is refused whole, as a client's output is, not read on.
@Test func anAppwriteAnswerPastTheLimitIsRefused() async throws {
    let file = tmp().appendingPathComponent("answer-\(UUID().uuidString).json")
    try Data(repeating: 0x20, count: 100).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(try await DatabaseEngines.answer(URLRequest(url: file), from: "cloud", limit: 100).0.count == 100)
    await #expect(throws: DatabaseFailure.self) {
        _ = try await DatabaseEngines.answer(URLRequest(url: file), from: "cloud", limit: 99)
    }
}

/// A mysql or duckdb failure is a refused change when it names the read-only run, else its first line, else the client.
@Test(arguments: [
    ("ERROR 1792: Cannot execute statement in a READ ONLY transaction.\n", DatabaseFailure.change),
    ("ERROR 1146: Table 'x' doesn't exist\nmore\n", .failed("ERROR 1146: Table 'x' doesn't exist")),
    ("", .failed("mysql failed"))
])
func aClientsFailureIsReadFromWhatItSaid(said: String, failure: DatabaseFailure) {
    #expect(DatabaseEngines.failure(said, readOnly: "READ ONLY transaction", client: "mysql") == failure)
}
