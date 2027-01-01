import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// When the compaction's words leave the row.

/// A compaction beside the turn, or one cut short, sends no hook when it is over: the agent's next tool, the turn's end
/// and an interrupt take its words off the row. A subagent's tool says nothing of it.
@Test func aCompactionWithNoEndLeavesNoWords() {
    let ends: [(String, (inout LiveSession.State) -> Void)] = [
        ("tool", { $0.tool("PreToolUse", agent: nil) }), ("turn's end", { $0.hook(.done) }),
        ("interrupt", { $0.detector.override(.idle, because: "Esc") })
    ]
    for (name, end) in ends {
        var s = hooked()
        s.hook(.working)
        _ = s.sync()
        s.hook(.compacting, trigger: "auto")
        s.tool("PreToolUse", agent: "a1")
        #expect(s.record.compacting, "\(name)")
        end(&s)
        _ = s.sync()
        #expect(s.record.summary.isEmpty, "\(name)")
    }
}

/// A compaction that starts during another keeps the row's words from before the first, not the first's own; a prompt
/// meanwhile leaves none to put back.
@Test(arguments: [(false, "Asked what to do next"), (true, "")])
func aSecondCompactionPutsBackTheWordsFromBeforeTheFirst(prompted: Bool, summary: String) {
    var s = hooked()
    s.hook(.done)
    _ = s.sync()
    s.record.summary = "Asked what to do next"
    s.hook(.compacting, trigger: "auto")
    s.hook(.compacting, trigger: "auto")
    if prompted { s.hook(.working) }
    #expect(s.record.compacting)
    s.hook(.compacted)
    #expect(s.record.summary == summary)
}

/// Pi reports its own: the row says so meanwhile, and then again what it did before. With nothing to do, which Pi calls
/// an error, its chat gets a note. One that failed is an error.
@Test(arguments: [
    (nil, AgentStatus.done, false), ("Nothing to compact (session too small)", .done, true),
    ("Already compacted", .done, true), ("No API key", .error, false)
])
func aCompactionWithNothingToDoIsNoError(why: String?, status: AgentStatus, isNoted: Bool) {
    var s = hooked()
    let before = "The slot is freed too early", error = why.map { "Compaction failed: " + $0 }
    s.record.summary = before
    s.apply(.init(state: "working", msg: "Compacting context", app: "pi"))
    _ = s.sync()
    #expect(s.record.compacting && s.record.status == .working)
    s.apply(.init(state: why == nil ? "done" : "error", msg: error, app: "pi"))
    _ = s.sync()
    #expect(s.record.status == status && s.record.summary == (status == .error ? error : before))
    #expect(s.kept.permissions.map(\.what) == (isNoted ? [why ?? ""] : []))
    #expect(s.stoppedWords == s.kept.permissions.count)   // so the page reads the chat again
}

/// Through the hooks: the summary's own thread, which has no type, ends an idle compaction's words; a subagent that ends
/// doesn't, and a Stop does though the row stays working for its command.
@Test func aCompactionsWordsGoWithItsThreadOrAHeldStop() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: "sleep 30"))
    let live = try #require(p.d.sessions.existing(s.id))
    func hook(_ event: String, _ name: String, type: String? = nil, tasks: [JSONValue]? = nil) async throws {
        var hook = SessionHook(id: s.id, event: event, backgroundTasks: tasks, hookName: name)
        hook.agentType = type
        if name == "SubagentStop" { hook.agentId = "a1" }
        if name == "PreCompact" { hook.trigger = "auto" }
        _ = try await p.c.call(hook)
    }
    try await hook("working", "UserPromptSubmit")
    try await hook("done", "Stop")
    try await hook("compacting", "PreCompact")
    try await hook("subagent", "SubagentStop", type: "Explore")
    #expect(live.snapshot.compacting)
    try await hook("subagent", "SubagentStop", type: "")
    #expect(!live.snapshot.compacting && live.snapshot.status == .done)
    try await hook("working", "UserPromptSubmit")
    try await hook("compacting", "PreCompact")
    let tests: JSONValue = .obj(["id": "b1", "type": "shell", "status": "running", "command": "npm test"])
    try await hook("done", "Stop", tasks: [tests])
    #expect(!live.snapshot.compacting && live.snapshot.status == .working)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}
