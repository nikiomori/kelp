import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Claude Code stops after each turn of a /goal and goes on until its check says met: the row says working (and the
/// goal) until the transcript has that answer, then done.
@Test func aStopWithAGoalOpenIsDoneOnlyOnceTheGoalIsMet() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    let transcript = p.root.appendingPathComponent("\(UUID().uuidString).jsonl")
    func line(_ id: String, met: Bool) -> String {
        #"{"type":"attachment","uuid":"\#(id)","attachment":{"type":"goal_status","met":\#(met),"condition":"tests pass"}}"#
            + "\n"
    }
    try line("g1", met: false).write(to: transcript, atomically: true, encoding: .utf8)
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    _ = try await p.c.call(
        "session.hook", .obj(["id": .string(s.id), "event": "working", "transcript": .string(transcript.path)]))
    _ = try await p.c.call(
        "session.hook", .obj(["id": .string(s.id), "event": "done", "transcript": .string(transcript.path)]))
    #expect(try await waitFor { try await record()?.goal == "tests pass" })
    #expect(try await record()?.status == .working)
    try (line("g1", met: false) + line("g2", met: true)).write(to: transcript, atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { try await record()?.status == .done })
    #expect(try await record()?.goal == nil)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// The first Stop of a /goal comes before its first check is written, and an older goal's answer may be the last one there:
/// the row goes by the prompt until the check says, and doesn't flash Done, with its notification, on the way. Another
/// agent's turn is over with its Stop, since it writes down no check.
@Test(arguments: ["claude", "codex", "qwen"]) func aGoalsFirstStopIsntDone(agent: String) async throws {
    let p = try daemon(agents: [
        AgentManifest(id: agent, name: "Fake", command: "/bin/bash", args: ["-c", staysUp])
    ])
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: agent))
    let transcript = p.root.appendingPathComponent("\(UUID().uuidString).jsonl")
    func line(_ id: String, met: Bool) -> String {
        #"{"type":"attachment","uuid":"\#(id)","attachment":{"type":"goal_status","met":\#(met),"condition":"docs built"}}"#
            + "\n"
    }
    try line("old", met: true).write(to: transcript, atomically: true, encoding: .utf8)
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    _ = try await p.c.call(SessionHook(id: s.id, event: "working", transcript: transcript.path, goal: "tests pass"))
    _ = try await p.c.call(SessionHook(id: s.id, event: "done", transcript: transcript.path))
    let checks = agent == "claude"
    #expect(try await record()?.status == (checks ? .working : .done))
    #expect(try await record()?.goal == (checks ? "tests pass" : nil))
    guard checks else { return }
    try (line("old", met: true) + line("new", met: true)).write(to: transcript, atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { try await record()?.status == .done })
}

/// OpenCode doesn't rest between two turns toward its goal, and says at the end of each that it goes on. The row works
/// on with the goal, whatever agent it started is still at work, until a turn is over that nothing follows.
@Test(arguments: [("done", AgentStatus.done), ("error", .error)])
func anAgentThatSaysItGoesOnWorksTowardItsGoal(end: String, status: AgentStatus) async throws {
    let p = try daemon(agents: [
        AgentManifest(id: "opencode", name: "Fake", command: "/bin/bash", args: ["-c", staysUp])
    ])
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: "opencode"))
    let live = try #require(p.d.sessions.live[s.id])
    _ = try await p.c.call(SessionHook(id: s.id, event: "subagent", hookName: "SubagentStart", agentId: "a"))
    for goal in ["tests pass", "tests and docs pass"] {
        _ = try await p.c.call(SessionHook(id: s.id, event: "done", hookName: "Stop", goal: goal))
        #expect(live.snapshot.status == .working && live.snapshot.goal == goal && !live.isHeld)
    }
    _ = try await p.c.call(SessionHook(id: s.id, event: "subagent", hookName: "SubagentStop", agentId: "a"))
    _ = try await p.c.call(SessionHook(id: s.id, event: end, hookName: end == "done" ? "Stop" : nil))
    #expect(live.snapshot.status == status && live.snapshot.goal == nil)
}

/// A prompt's /goal is the goal it sets ("clear" sets none), and a <task-notification> prompt names the background
/// tasks that ended; a prompt that merely mentions either is neither.
@Test func aPromptsGoalAndEndedTasksAreRead() {
    func prompt(_ text: String) -> JSONValue { .obj(["hook_event_name": "UserPromptSubmit", "prompt": .string(text)]) }
    let goals: [(String, String?)] = [
        ("/goal  tests pass ", "tests pass"), ("/goal clear", nil), ("/goals are nice", nil)
    ]
    for (text, goal) in goals { #expect(SessionHook.goal(of: prompt(text)) == goal, "\(text)") }
    let stop: JSONValue = .obj(["hook_event_name": "Stop", "open_goal": "tests pass"])   // Kelp's plugin says so
    #expect(SessionHook.goal(of: stop) == "tests pass")
    let notice =
        "<task-notification>\n<task-id>b1</task-id>\n<tool-use-id>toolu_1</tool-use-id>\n<status>completed</status>"
    let ended: [(String, [String]?)] = [(notice, ["b1", "toolu_1"]), ("run <task-id>b1</task-id>", nil)]
    for (text, tasks) in ended { #expect(SessionHook.endedTasks(of: prompt(text)) == tasks, "\(text)") }
    let failed =
        notice + "\n<summary>Background command \"npm test\" failed (exit code 1)</summary>\n</task-notification>"
    let stopped = "<task-notification>\n<task-id>b2</task-id>\n<summary>Background command \"x\" was stopped</summary>"
    let exits: [(String, [String: Int]?)] = [
        (failed, ["b1": 1, "toolu_1": 1]), (stopped, nil), (failed + "\n" + stopped, ["b1": 1, "toolu_1": 1]),
        ("run (exit code 1)", nil)
    ]
    for (text, codes) in exits { #expect(SessionHook.endedExits(of: prompt(text)) == codes, "\(text)") }
}

/// A Stop while a command it started in the background runs: working, the command on the record, until it's woken.
@Test func aStopWhileItsCommandRunsIsNotDone() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    let tests: JSONValue = .obj(["id": "b1", "type": "shell", "status": "running", "command": "npm test"])
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    _ = try await p.c.call(
        "session.hook", .obj(["id": .string(s.id), "event": "done", "background_tasks": .array([tests])]))
    #expect(try await waitFor { try await record()?.background == ["npm test"] })
    #expect(try await record()?.status == .working)
    #expect(try await record()?.awaiting == "npm test")
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))   // the <task-notification> turn
    #expect(try await waitFor { try await record()?.awaiting == nil })
    _ = try await p.c.call(
        "session.hook", .obj(["id": .string(s.id), "event": "done", "background_tasks": .array([])]))
    #expect(try await waitFor { try await record()?.status == .done })
    #expect(try await record()?.background == nil)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// A server left from an earlier turn is listed but never waited for; tests it sends to the background mid-turn are on
/// the record at once, while it asks too. It waits for them only once a Stop says so, and they go when told they ended.
/// The server listens on a port, which is what makes it one: it may open the port only after the Stop. Its shell has
/// the command with its quotes written in one of two ways.
@Test(arguments: [#"'"'"'"#, #"'\''"#])
func aServerIsNotAwaitedAndTestsAreOnceItsTurnStops(quote: String) async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let serve = "python3 -m http.server 0 --bind '127.0.0.1'"
    let run = "eval '\(serve.replacing("'", with: quote))' >/dev/null 2>&1 & wait"
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: run))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    func hook(_ event: String, _ tasks: [JSONValue]? = nil) async throws {
        _ = try await p.c.call(SessionHook(id: s.id, event: event, backgroundTasks: tasks))
    }
    let server: JSONValue = .obj(["id": "b1", "type": "shell", "status": "running", "command": .string(serve)])
    try await hook("working")
    try await hook("done", [server])
    #expect(try await waitFor(20) { try await record()?.status == .done })
    #expect(try await record()?.background == [serve])
    #expect(try await record()?.awaiting == nil)
    try await hook("working")
    let tests = AgentCommand(id: "t1", command: "npm test", started: Date(), ended: Date(), outcome: .background)
    _ = try await p.c.call(SessionHook(id: s.id, event: "command", command: tests))
    try await hook("waiting")
    #expect(try await waitFor { try await record()?.status == .waiting })
    #expect(try await record()?.background == [serve, "npm test"])
    let tasks: [JSONValue] = [server, .obj(["id": "b2", "type": "shell", "status": "running", "command": "npm test"])]
    try await hook("done", tasks)
    #expect(try await waitFor { try await record()?.awaiting == "npm test" })
    var ended = SessionHook(id: s.id, event: "working")
    ended.endedTasks = ["b2", "t1"]
    _ = try await p.c.call(ended)
    #expect(try await waitFor { try await record()?.background == [serve] })
    #expect(try await record()?.awaiting == nil)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// A command that turns out to be a server after the Stop leaves the row waiting for the other one still running, not
/// Done.
@Test func theNextCommandIsAwaitedWhenTheFirstIsAServer() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let serve = "python3 -m http.server 0 --bind 127.0.0.1"
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: "read x; \(serve) >/dev/null 2>&1 & wait"))
    let ls = try #require(p.d.sessions.existing(s.id))
    let tasks: [JSONValue] = [serve, "npm test"].enumerated().map { index, command in
        .obj(["id": .string("b\(index)"), "type": "shell", "status": "running", "command": .string(command)])
    }
    _ = try await p.c.call(SessionHook(id: s.id, event: "working"))
    _ = try await p.c.call(SessionHook(id: s.id, event: "done", backgroundTasks: tasks))
    #expect(ls.snapshot.awaiting == serve)
    #expect(!ls.awaitNext(.distantPast))   // an older Stop's wait moves nothing
    _ = try await p.c.call(SessionWrite(id: s.id, text: "\n"))   // the server opens its port only now
    #expect(try await waitFor(30) { ls.snapshot.awaiting != serve })
    #expect(ls.snapshot.status == .working && ls.snapshot.awaiting == "npm test")
}

/// A turn that ends with a question to the user is over though its command or subagent still runs: the row says so, and
/// lists the command. The command's end wakes the agent as ever, and a Stop that asks nothing is held again.
@Test(arguments: ["shell", "subagent"])
func aStopThatAsksTheUserIsDoneWhileItsWorkRuns(type: String) async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: "sleep 30"))
    func record() -> Session? { p.d.sessions.existing(s.id)?.snapshot }
    let work: JSONValue = .obj(["id": "b1", "type": .string(type), "status": "running", "command": "npm test"])
    for (reply, status) in [
        ("The tests are running.", AgentStatus.working), ("The tests are running. Which do you pick, 1A or 1B?", .done),
        ("1A it is; the tests still run.", .working)
    ] {
        _ = try await p.c.call(SessionHook(id: s.id, event: "working"))
        #expect(record()?.status == .working)
        var stop = SessionHook(id: s.id, event: "done", backgroundTasks: [work], hookName: "Stop")
        stop.reply = reply
        _ = try await p.c.call(stop)
        #expect(record()?.status == status)
        #expect(record()?.background == (type == "shell" ? ["npm test"] : nil))
        #expect(record()?.awaiting == (type == "shell" && status == .working ? "npm test" : nil))
    }
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// A turn that ends with its command or subagent running has answered: the row stays working, unread and not
/// quiet, until the agent goes on, with a prompt or with a tool of its own. A subagent's tool isn't the agent going on.
/// A goal, a failure, and a server left running answer nothing of the kind.
@Test(
    arguments: [
        ("shell", "npm test", "working"), ("subagent", "", "tool")
    ])
func aStopWithItsWorkRunningHasAnswered(type: String, command: String, wakes: String) async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: "sleep 30"))
    let live = try #require(p.d.sessions.existing(s.id))
    let work: JSONValue = .obj([
        "id": "b1", "type": .string(type), "status": "running", "command": .string(command)
    ])
    _ = try await p.c.call(SessionHook(id: s.id, event: "working"))
    #expect(!live.snapshot.answeredAtWork)
    _ = try await p.c.call(SessionHook(id: s.id, event: "done", backgroundTasks: [work], hookName: "Stop"))
    #expect(live.snapshot.answeredAtWork && live.snapshot.unread)
    let quiet = live.state.withLock { $0.noteQuiet(now: Date(timeIntervalSinceNow: 900)) }
    #expect(!quiet)   // no news is what's expected now
    live.tool("PreToolUse", agent: "a1")
    #expect(live.snapshot.answeredAtWork)
    if wakes == "tool" {
        live.tool("PreToolUse", agent: nil)
    } else {
        _ = try await p.c.call(SessionHook(id: s.id, event: "working"))
    }
    #expect(live.snapshot.status == .working && live.snapshot.answered == nil)
    _ = live.stop([work], goal: nil, failure: "API Error: 500")
    #expect(live.snapshot.status == .working && live.snapshot.answered == nil)
    _ = live.stop([work], goal: nil)
    #expect(live.snapshot.answeredAtWork)
    _ = live.stop([], goal: nil)   // the work ended
    #expect(live.snapshot.status == .done && live.snapshot.answered == nil)
    _ = live.stop([], goal: GoalStatus(met: false, condition: "all pass", id: "g"))
    #expect(live.snapshot.status == .working && live.snapshot.answered == nil)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// An agent that asked while its subagent works isn't paused, because a pause would end the subagent; once that work is
/// done it is like any other.
@Test func anAgentThatAskedWhileItsSubagentWorksIsNotPaused() async throws {
    let agent = AgentManifest(
        id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", "sleep 30", "x"], resumeArgs: ["--resume"])
    let w = try await world(agents: [agent])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "sleepy"))
    let live = try #require(w.d.sessions.existing(s.id))
    for (tasks, pausable) in [([JSONValue.obj(["id": "a1", "type": "subagent"])], false), ([], true)] {
        _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
        var stop = SessionHook(id: s.id, event: "done", backgroundTasks: tasks, hookName: "Stop")
        stop.reply = "Which do you pick, 1A or 1B?"
        _ = try await w.c.call(stop)
        #expect(live.snapshot.status == .done)
        #expect(live.losesNothing(live.snapshot, parents: []) == pausable)
    }
}

/// A Kelp question a background command asks (`kelp browser ask`) still asks after the turn's Stop.
@Test func aQuestionFromABackgroundCommandOutlivesTheStop() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    let live = try #require(p.d.sessions.existing(s.id)), question = "Hand the page back when you're done"
    _ = try await p.c.call(SessionHook(id: s.id, event: "working"))
    let asked = Task { await p.d.sessions.permissions.waitForKelp(live, question: question, within: 20) }
    #expect(try await waitFor { try await record()?.status == .waiting })
    let ask: JSONValue = .obj(["id": "b1", "type": "shell", "status": "running", "command": "kelp browser ask \"Hand\""]
    )
    _ = try await p.c.call(SessionHook(id: s.id, event: "done", backgroundTasks: [ask]))
    #expect(try await waitFor { try await record()?.background?.isEmpty == false })   // the Stop is in
    #expect(try await record()?.status == .waiting)
    asked.cancel()
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// A command the agent sent to the background runs until Claude Code says it ended, and ends with the exit code its
/// notice gives: failed for 1, stopped with none. One the program's end takes with it is stopped.
@Test func aBackgroundCommandEndsWhenItsNoticeComes() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func commands() async throws -> [String: AgentCommand] {
        Dictionary(uniqueKeysWithValues: try await p.c.call(SessionCommands(id: s.id)).map { ($0.id, $0) })
    }
    for id in ["t1", "t2", "t3"] {
        let sent = AgentCommand(id: id, command: "npm test \(id)", ended: Date(), outcome: .background)
        _ = try await p.c.call(SessionHook(id: s.id, event: "command", command: sent))
    }
    #expect(
        try await waitFor {
            let all = try await commands()
            return all.count == 3 && all.values.allSatisfy(\.runs)
        })
    var ended = SessionHook(id: s.id, event: "working")
    ended.endedTasks = ["b1", "t1", "b2", "t2"]
    ended.endedExits = ["b1": 1, "t1": 1]
    _ = try await p.c.call(ended)
    #expect(try await waitFor { try await commands()["t1"]?.outcome == .failed })
    let after = try await commands()
    #expect(after["t1"]?.exitCode == 1 && after["t2"]?.outcome == .stopped && after["t3"]?.runs == true)
    let live = try #require(p.d.sessions.existing(s.id))   // an ended session's commands are its own
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
    #expect(try await waitFor { live.commands.first { $0.id == "t3" }?.outcome == .stopped })
}
