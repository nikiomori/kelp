import Agents
import Core
import CoreEvents
import Foundation
import SQLite3
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// A turn whose subagents go on isn't over, for the agents with no hooks that say it is (`SubagentWatch.settle`).

private let crushID = "bf5182b0-49dd-4771-8390-bda060cd8126"

/// An agent that reports the lines it gets, or draws them, and has sent two others.
private struct Untold {
    let agent: String, w: (d: Daemon, c: RPCClient, root: URL), id: String, home = tmp()
    var live: LiveSession
    /// Its row as the app got it, from the end of its turn on.
    private let told = OSAllocatedUnfairLock(initialState: [Session]())
    var row: Session? { told.withLock(\.last) }
    var tasks: [String] { (row?.runningSubagents ?? []).map { $0.task ?? $0.id }.sorted() }
    var states: [AgentStatus] {
        told.withLock { $0.reduce(into: []) { if $0.last != $1.status { $0.append($1.status) } } }
    }

    init(_ agent: String) async throws {
        self.agent = agent
        try Paths.ensure(home.appendingPathComponent("logs"))
        try Paths.ensure(home.appendingPathComponent(".crush"))
        let script = """
            echo ready; stty -echo; exec 3>>'\(home.path)/logs/agent.log'
            while IFS= read -r line; do
              line=${line//$'\\033'/}
              case $line in draw*) printf '%b' "${line#draw}" ;; *) printf '\\033]7501;%s\\007' "$line" ;; esac
            done
            """
        let chat = agent == "crush" ? ["--session", crushID] : ["--resume", "mine"]
        w = try daemon(agents: [
            AgentManifest(id: agent, name: "Untold", command: "/bin/bash", args: ["-c", script] + chat)
        ])
        w.c.onEvent = { [told] event in
            guard let row = event as? Session, row.agent == agent else { return }
            told.withLock { if !$0.isEmpty || row.answered == true { $0.append(row) } }
        }
        id = try await w.c.call(SessionCreate(cwd: home.path, agent: agent)).id
        live = try #require(w.d.sessions.existing(id))
        switch agent {
        case "crush":
            func called(_ name: String) -> String {
                #"{"type":"tool_call","data":{"id":"\#(name)","input":"{\"label\":\"\#(name)\"}"}}"#
            }
            func began(_ name: String) -> String {
                #"{"type":"tool_result","data":{"tool_call_id":"\#(name)","name":"agent_dispatch","#
                    + #""metadata":"{\"label\":\"amy-\#(name)\"}"}}"#
            }
            try write(
                """
                CREATE TABLE messages (session_id TEXT, role TEXT, parts TEXT, created_at INTEGER);
                INSERT INTO messages VALUES
                    ('\(crushID)', 'assistant', '[\(called("One")),\(called("Two"))]', 9000000000),
                    ('\(crushID)', 'tool', '[\(began("One")),\(began("Two"))]', 9000000000);
                """)
        case "hermes":
            try write(
                """
                CREATE TABLE sessions (id TEXT, source TEXT, parent_session_id TEXT, title TEXT, started_at REAL,
                    ended_at REAL);
                INSERT INTO sessions VALUES ('mine', 'local', NULL, NULL, 1, NULL),
                    ('one', 'subagent', 'mine', 'Subagent: One', 9e9, NULL),
                    ('two', 'subagent', 'mine', 'Subagent: Two', 9e9, NULL);
                """)
        default: break
        }
        says("state=working")
        try #require(try await waitFor(20) { live.snapshot.status == .working })
        if agent == "muse" {   // which tells of them
            for name in ["One", "Two"] {
                says("state=working:id=agent-\(name):title=\(Data(name.utf8).base64EncodedString())")
            }
            says("state=working:id=term-1f")   // a server that it leaves on
        }
        says("state=done")
        try #require(try await waitFor(20) { row != nil })
    }

    func says(_ report: String) { live.write(Data((report + "\n").utf8)) }
    func draws(_ screen: String) { says(#"draw\033[2J\033[H"# + screen + #"\033[?2026l"#) }

    /// One of the two is done.
    func ended(_ name: String) throws {
        switch agent {
        case "crush":
            let report = #"[{"type":"sub_agent_report","data":{"label":"amy-\#(name)","output":"Fine."}}]"#
            try write("INSERT INTO messages VALUES ('\(crushID)', 'user', '\(report)', 9000000001)")
        case "hermes": try write("UPDATE sessions SET ended_at = 9e9 WHERE title = 'Subagent: \(name)'")
        default: says("state=clear:id=agent-\(name)")
        }
    }

    private func write(_ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        let file = home.appendingPathComponent(agent == "crush" ? ".crush/crush.db" : "state.db")
        try #require(sqlite3_open(file.path, &handle) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }
}

/// It ends with the last of them, unless one's end wakes the agent: then with that turn. The row has those still at
/// work, also while the agent goes on by itself. Done comes once.
@Test(arguments: ["crush", "hermes", "muse"], ["no one", "the first", "the last"])
func aTurnWithoutHooksGoesOnWhileItsSubagentsWork(agent: String, wakes: String) async throws {
    let chat = try await Untold(agent)
    defer { chat.w.d.stop() }
    #expect(chat.row?.answeredAtWork == true && chat.row?.unread == true && chat.tasks == ["One", "Two"])
    _ = chat.live.change { $0.unread = false }
    chat.says("state=idle")   // as Crush does at its terminal's focus
    try chat.ended("One")
    #expect(try await waitFor(20) { chat.tasks == ["Two"] })
    #expect(chat.row?.answeredAtWork == true && chat.row?.unread == false)
    if wakes == "the first" {
        chat.says("state=working")
        if agent == "muse" { chat.says("state=working:id=followup") }
        #expect(try await waitFor(20) { chat.row?.answered == nil })
    }
    try chat.ended("Two")
    if wakes == "the first" { #expect(try await waitFor(20) { chat.tasks.isEmpty }) }
    // Muse says that it is done at the end of the last one too, before it goes on.
    if wakes == "the last" { for state in ["done", "working"] { chat.says("state=\(state)") } }
    if wakes != "no one" { chat.says("state=done") }
    #expect(try await waitFor(20) { chat.row?.status == .done })
    #expect(chat.states == [.working, .done])
}

/// A message sent meanwhile goes in at once, and the turn that it begins is held for them again.
@Test(arguments: ["crush", "muse"]) func aMessageGoesInWhileATurnIsHeld(agent: String) async throws {
    let chat = try await Untold(agent)
    defer { chat.w.d.stop() }
    _ = try await chat.w.c.call(SessionSend(id: chat.id, text: "state=working"))
    #expect(try await waitFor(20) { chat.row?.answered == nil })
    #expect(chat.tasks == ["One", "Two"])
    chat.says("state=done")
    #expect(try await waitFor(20) { chat.row?.answeredAtWork == true })
    for name in ["One", "Two"] { try chat.ended(name) }
    #expect(try await waitFor(20) { chat.row?.status == .done })
    #expect(chat.states == [.working, .done])
}

/// A stop leaves them at work. The turn isn't done once they are, and what waited for its end stays the user's to send.
/// The agent reports the stop, or only prints it.
@Test(arguments: ["state=idle", "draw Interrupted"])
func aMessageWaitsOnAfterAStopThatLeavesSubagentsAtWork(stopped: String) async throws {
    let chat = try await Untold("crush"), later = "state=error"
    defer { chat.w.d.stop() }
    chat.says("state=working")
    #expect(try await waitFor(20) { chat.row?.answered == nil })
    _ = try await chat.w.c.call(SessionNext(id: chat.id, add: later))
    _ = try await chat.w.c.call(SessionStop(id: chat.id))
    chat.says(stopped)
    #expect(try await waitFor(20) { chat.row?.answeredAtWork == true })
    for name in ["One", "Two"] { try chat.ended(name) }
    #expect(try await waitFor(20) { chat.tasks.isEmpty && chat.row?.status != .working })
    #expect(chat.row?.next == [later] && chat.row?.nextHeld == 1 && chat.states == [.working, .idle])
    #expect(chat.row?.summary == "Stopped by you" && chat.row?.unread == false)

    chat.says("state=working")
    #expect(try await waitFor(20) { chat.row?.status == .working })
    _ = try await chat.w.c.call(SessionStop(id: chat.id))
    chat.says(stopped)
    #expect(try await waitFor(20) { chat.row?.status == .idle })
    #expect(chat.row?.next == [later] && chat.row?.summary == "Stopped by you")
}

/// The kelpd that takes over goes on with it.
@Test(arguments: ["crush", "hermes", "muse"])
func aTurnWithoutHooksIsHeldThroughAnUpdate(agent: String) async throws {
    var chat = try await Untold(agent)
    defer { chat.w.d.stop() }
    let next = try Daemon(root: chat.w.root)
    try next.start(adopting: try #require(chat.w.d.handOver()) as Handover)
    defer { next.stop() }
    let live = try #require(next.sessions.existing(chat.id))
    chat.live = live
    try chat.ended("One")
    #expect(try await waitFor(20) { live.snapshot.runningSubagents.map(\.task) == ["Two"] })
    #expect(live.snapshot.answeredAtWork)
    try chat.ended("Two")
    #expect(try await waitFor(20) { live.snapshot.status == .done })
}

/// What one of them asks is over with its answer, and the turn goes on as before. No key stops them. A failure ends it.
@Test func aTurnWithoutHooksIsHeldOverAQuestion() async throws {
    let chat = try await Untold("crush")
    defer { chat.w.d.stop() }
    chat.says("state=blocked:kind=permission")
    #expect(try await waitFor(20) { chat.row?.status == .waiting })
    chat.says("state=done")
    #expect(try await waitFor(20) { chat.row?.answeredAtWork == true })
    #expect(chat.tasks == ["One", "Two"])
    await #expect(throws: RPCError.agentsWork(of: "Untold")) {
        try await chat.w.c.call(SessionStop(id: chat.id))
    }
    chat.says("state=error")
    #expect(try await waitFor(20) { chat.states == [.working, .waiting, .working, .error] })
    #expect(chat.tasks.isEmpty)
}

/// Its own turn is over, so what Crush asks at rest is told meanwhile, and a program in its terminal waits for nobody.
/// The turn is held until that is over too.
@Test func whatCrushAsksAtRestIsToldWhileItsTurnIsHeld() async throws {
    let chat = try await Untold("crush")
    defer { chat.w.d.stop() }
    chat.draws(#" ╭──╮\n │ $ make  user ● running  │\n   > Ready...\n ::: \033[?25h"#)
    #expect(try await waitFor(20) { try await chat.w.c.call(SessionRead(id: chat.id, screen: true)).contains("●") })
    for _ in 0..<3 { _ = chat.live.tick() }
    #expect(chat.live.snapshot.status == .working)

    chat.draws(#"    ?  Keep this checkpoint?\n\n      Keep       Discard       Redo with notes\033[?25l"#)
    #expect(try await waitFor(20) { chat.row?.status == .waiting && chat.row?.choices == ["Keep", "Discard"] })
    for name in ["One", "Two"] { try chat.ended(name) }
    #expect(try await waitFor(20) { chat.tasks.isEmpty })
    #expect(chat.row?.status == .waiting)
    chat.draws(#"   > Ready...\033[?25h"#)
    #expect(try await waitFor(20) { chat.states == [.working, .waiting, .working, .done] })
}
