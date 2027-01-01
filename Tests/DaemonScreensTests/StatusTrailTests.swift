import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A running session is listed with the revision its last change went out with. With an older one the app keeps the copy it
/// has, and a list read after a reconnect never brought back a change it had missed.
@Test func aRunningSessionIsListedWithItsRevision() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "waiting"))
    #expect(
        try await waitFor(10) {
            let saved = try w.d.sessions.store.session(s.id)
            let listed = try await w.c.call(SessionList()).first { $0.id == s.id }
            return saved?.status == .waiting && listed?.revision == saved?.revision
        })
}

/// The trail says what a session's status went through and what it heard, a hook that changed nothing too. It outlives the
/// program, hears the hook that comes too late, and goes with the session.
@Test func theTrailSaysWhatASessionWentThrough() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    func hook(_ event: String, _ type: String? = nil) async throws {
        _ = try await w.c.call(
            SessionHook(id: s.id, event: event, notification: type.map { .obj(["notification_type": .string($0)]) }))
    }
    try await hook("working")
    try await hook("waiting", "auth_success")
    try await hook("waiting", "permission_request")
    try await hook("done")
    _ = try await w.c.call(SessionKill(id: s.id))
    #expect(try await waitFor(10) { w.d.sessions.existing(s.id) == nil })
    try await hook("working")
    #expect(try await waitFor(5) { try await w.c.call(SessionTrail(id: s.id)).contains("nothing runs here") })
    let trail = try await w.c.call(SessionTrail(id: s.id))
    var rest = Substring(trail)
    for line in [
        "hook working", "idle → working  hook: working", "hook waiting auth_success: asks nothing",
        "hook waiting permission_request",
        "working → waiting  hook: waiting", "hook done", "stop: done", "waiting → done  hook: done",
        "hook working: nothing runs here"
    ] {
        let found = try #require(rest.range(of: line), "no \(line) in\n\(trail)")
        rest = rest[found.upperBound...]
    }
    #expect(trail.split(separator: "\n").allSatisfy { $0.contains("  up ") })

    let file = try #require(try w.d.sessions.trail(s.id)).url
    #expect(FileManager.default.fileExists(atPath: file.path))
    w.d.sessions.discard(try #require(try w.d.sessions.store.session(s.id)))
    #expect(!FileManager.default.fileExists(atPath: file.path))
    await #expect(throws: RPCError.self) { try await w.c.call(SessionTrail(id: s.id)) }
}

/// A session's last lines are still being written as it ends: who reads its trail then gets them all, and a hook that
/// comes late goes after them.
@Test func anEndedSessionsTrailHasItsLastLines() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    let ls = try #require(w.d.sessions.existing(s.id))
    _ = try await w.c.call(SessionKill(id: s.id))
    #expect(try await waitFor(10) { w.d.sessions.existing(s.id) == nil })
    for n in 0..<1000 { ls.trail.add("line \(n)") }
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    let lines = try await w.c.call(SessionTrail(id: s.id)).split(separator: "\n")
    #expect(lines.suffix(2).first?.hasSuffix("line 999") == true && lines.last?.hasSuffix("nothing runs here") == true)
}

/// A program's own idle after work goes out as a finished turn, unread: a row that said Idle told nobody it had finished.
/// The trail keeps what the program really said. After Esc it isn't one: a row that says done would tell them what they did.
@Test func aProgramsIdleAfterWorkFinishesItsTurn() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    _ = try await w.c.call(SessionReport(id: s.id, state: "working"))
    _ = try await w.c.call(SessionReport(id: s.id, state: "idle"))
    #expect(
        try await waitFor(10) {
            let listed = try await w.c.call(SessionList()).first { $0.id == s.id }
            return listed?.status == .done && listed?.unread == true
        })
    #expect(try await w.c.call(SessionTrail(id: s.id)).contains("working → done  reported by the program: idle"))

    func status() async throws -> AgentStatus? { try await w.c.call(SessionList()).first { $0.id == s.id }?.status }
    _ = try await w.c.call(SessionReport(id: s.id, state: "working"))
    #expect(try await waitFor(5) { try await status() == .working })
    _ = try await w.c.call(SessionWrite(id: s.id, base64: Data([0x1B]).base64EncodedString()))
    _ = try await w.c.call(SessionReport(id: s.id, state: "idle"))
    #expect(try await waitFor(5) { try await status() == .idle })
}

/// The id comes from outside and names a file: only a session Kelp has gets one, read or written.
@Test func aTrailIsOnlyASessionsOwn() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let outside = root.appendingPathComponent("outside.trail")
    try Data("not a trail".utf8).write(to: outside)
    await #expect(throws: RPCError.self) { try await c.call(SessionTrail(id: "../outside")) }
    _ = try await c.call(SessionHook(id: "../outside", event: "done"))
    #expect(try String(contentsOf: outside, encoding: .utf8) == "not a trail")
}

/// Past its limit a trail keeps its newer half, in whole lines.
@Test func aTrailKeepsItsNewerHalf() throws {
    let dir = tmp()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let t = StatusTrail(history: dir, session: "s"), filler = String(repeating: "x", count: 100)
    let lines = 2 * StatusTrail.limit / 100
    for i in 0..<lines { t.add("\(i) \(filler)") }
    let kept = t.read()
    #expect(kept.utf8.count <= StatusTrail.limit)
    #expect(kept.utf8.count > StatusTrail.limit / 4)
    #expect(kept.hasSuffix("\(lines - 1) \(filler)\n"))
    #expect(kept.split(separator: "\n").allSatisfy { $0.contains("  up ") && $0.hasSuffix(filler) })
}

/// The history the Agents Overview draws comes from the trails: each agent's status changes in the span, the status it had
/// when the span began first, and nothing of a session that didn't change in it.
@Test func historyIsTheTrailsStatusChanges() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let start = Date()
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "done"))
    #expect(
        try await waitFor(10) {
            let mine = try await w.c.call(SessionHistory(since: start)).first { $0.session == s.id }
            return mine?.changes.map(\.status) == [.working, .done]
        })
    #expect(try await w.c.call(SessionHistory(since: Date().addingTimeInterval(60))).isEmpty)

    let trail = """
        2026-11-24T04:31:40.586+0300  up 992520  hook working UserPromptSubmit
        2026-11-24T04:31:40.586+0300  up 992520  idle → working  hook: working
        2026-11-24T04:44:26.521+0300  up 993286  working → done  hook: done
        2026-11-24T05:44:37.596+0300  up 996897  done → hibernated
        """
    let since = try #require(ISO8601DateFormatter().date(from: "2026-11-24T01:40:00Z"))
    let changes = StatusTrail.changes(StatusTrail.changes(trail), since: since)
    #expect(changes.map(\.status) == [.working, .done, .paused])
    #expect(changes.first?.at == since)
    #expect(changes.last?.at == ISO8601DateFormatter().date(from: "2026-11-24T02:44:37Z")?.addingTimeInterval(0.596))
}

/// The turns in a trail with a line a second: from when to when each went, with nothing where the trail doesn't say,
/// and "+" when it left something running.
@Test(arguments: [
    ("idle → working, working → waiting, waiting → working, working → done", "1–4"),
    ("idle → working, working → done, done → hibernated, idle → working", "1–2 4–"),
    // A question at the start is no turn: what it answers may begin one
    ("idle → waiting, waiting → idle, idle → exited", ""),
    ("idle → waiting, waiting → working, working → done", "2–3"),
    // Something runs on, over an update of Kelp too, until the agent is woken or closed
    ("idle → working, working → done +, done → done, done → working, working → done", "1–4+ 4–5"),
    ("idle → working, working → done +, done → exited", "1–3+"),
    ("idle → working, working → idle +", "1–+"),
    // Kelp went down in the middle, or the older half of the trail is gone
    ("idle → working, idle → working, working → error", "1–2 2–3"),
    ("idle → working, idle → hibernated", "1–2"),
    ("working → done, done → working", "–1 2–"),
    // An agent typed into a terminal: what ran before and after it was the user's own
    ("idle → working, working → idle, shell → claude, idle → working, claude → shell, idle → working", "4–5")
])
func theTurnsAreReadOffATrail(_ moves: String, _ turns: String) {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let trail = moves.components(separatedBy: ", ").enumerated().map { second, move in
        "\((start + Double(second + 1)).formatted(time))  up 7  "
            + move.replacingOccurrences(of: " +", with: "  hook" + StatusTrail.goesOn)
    }
    func words(_ at: Date?) -> String { at.map { "\(Int($0.timeIntervalSince(start).rounded()))" } ?? "" }
    let read = StatusTrail.turns(trail.joined(separator: "\n"))
    #expect(read.map { "\(words($0.began))–\(words($0.over))\($0.leaves ? "+" : "")" }.joined(separator: " ") == turns)
}

/// The Overview asks for the history at every agent's status change, so a trail that hasn't changed since it was read
/// is answered from memory (here it can't be read any more), and one that grew is read again.
@Test func anUnchangedTrailIsNotReadAgain() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let start = Date()
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    func statuses() async throws -> [AgentStatus]? {
        try await w.c.call(SessionHistory(since: start)).first { $0.session == s.id }?.changes.map(\.status)
    }
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "done"))
    #expect(try await waitFor(10) { try await statuses() == [.working, .done] })
    _ = try await statuses()   // the read before may have begun before the last line was in the file
    let trail = w.root.appendingPathComponent("history/\(s.id).trail").path
    let fm = FileManager.default
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: trail)
    #expect(try await statuses() == [.working, .done])
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: trail)
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    #expect(try await waitFor(10) { try await statuses() == [.working, .done, .working] })
}

/// A title typed or set by an agent, and what a program reports, reach the tab, the row and notifications as one plain
/// line: a newline or a return becomes a space, and a mark that turns text around goes.
@Test func titlesAndReportsArriveAsOnePlainLine() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    let said = "Fix\nlogin\r\u{202E}page"
    _ = try await w.c.call(SessionRename(id: s.id, title: said))
    _ = try await w.c.call(SessionReport(id: s.id, state: "working", message: said))
    let shown = try #require(try await w.c.call(SessionList()).first { $0.id == s.id })
    #expect(shown.title == "Fix login page")
    #expect(shown.summary == "Fix login page")
}
