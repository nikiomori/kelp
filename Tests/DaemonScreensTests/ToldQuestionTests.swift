import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What an agent that reports itself (OSC 7501) asks, told whole by its extension's hook (`Hooks.extensionJS`).

private struct Asking {
    let w: World, id: String
    var c: RPCClient { w.c }
    func row() async throws -> Session? { try await c.call(SessionList()).first { $0.id == id } }
    func report(_ state: String, _ message: String? = nil) async throws {
        _ = try await c.call(SessionReport(id: id, state: state, message: message))
    }
    func tell(_ tool: String, _ input: JSONValue) async throws {
        _ = try await c.call(
            "session.hook",
            .obj([
                "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
                "notification": .obj([
                    "notification_type": "permission_request", "tool_name": .string(tool), "tool_input": input
                ])
            ]))
    }
    /// Kelp's hook, waiting for the answer to what was told last.
    func wait() async throws -> Task<String?, Error> {
        let before = w.d.sessions.permissions.waits.withLock { $0[id]?.last?.token }
        let task = Task { try await c.call(SessionPermissionWait(id: id)) }
        #expect(
            try await waitFor(5) {
                let now = w.d.sessions.permissions.waits.withLock { $0[id]?.last?.token }
                return now != nil && now != before
            })
        return task
    }
}

private func asking(_ agent: String = "fake", hooks: HookTransport? = nil) async throws -> Asking {
    let w = try await world(agents: [
        AgentManifest(id: agent, name: "Fake", command: "/bin/zsh", args: ["-c", "cat"], hooks: hooks)
    ])
    let f = Asking(w: w, id: try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent)).id)
    try await f.report("working")
    return f
}

private let which = JSONValue.obj([
    "questions": .array([
        .obj(["question": "Which?", "options": .array([.obj(["label": "One"]), .obj(["label": "Two"])])])
    ])
])

/// The agent's own report of the dialog says less than its hook did, so the question stays. A pick goes to the hook,
/// since no menu can be read, and what the agent does next ends it.
@Test func aToldQuestionIsPickedThroughItsHook() async throws {
    let f = try await asking()
    defer { f.w.d.stop() }
    try await f.tell("AskUserQuestion", which)
    try await f.report("blocked", "Asking which")
    let row = try await f.row()
    #expect(row?.status == .waiting && row?.summary == "Which?" && row?.choices == ["One", "Two"])
    let waiting = try await f.wait()
    #expect(try await !f.c.call(SessionChoose(id: f.id, answer: "One", question: "An older one?")))
    try #require(try await f.c.call(SessionChoose(id: f.id, answer: "Two", question: "Which?")))
    #expect(try await waiting.value == #"{"Which?":"Two"}"#)
    #expect(try await f.row()?.status == .working)
    try await f.report("working")
    try await f.report("blocked", "Trust this folder?")   // no hook told this one
    try #require(try await waitFor { try await f.row()?.status == .waiting })   // once its menu was looked for
    let next = try await f.row()
    #expect(next?.summary == "Trust this folder?" && next?.choices == nil && next?.questions == nil)
}

/// Stop closes what an agent asks with its own key. Kilo's would open a field for what to do instead, so its hook says
/// no.
@Test(arguments: [("kilo", "deny"), ("fake", nil)] as [(String, String?)])
func aStopClosesAToldQuestion(agent: String, answer: String?) async throws {
    let f = try await asking(agent)
    defer { f.w.d.stop() }
    try await f.tell("Bash", .obj(["command": "npm test"]))
    let waiting = try await f.wait()
    #expect(try await f.c.call(SessionStop(id: f.id)) == nil)
    let closed = try await f.row()?.status == .working
    #expect(closed == (answer != nil))
    if !closed { f.w.d.sessions.permissions.answerPermission(f.id, nil) }
    #expect(try await waiting.value == answer)
}

/// The terminal goes from one dialog to the next with no work between them, and each is answered by itself.
@Test func toldQuestionsInARowAreAnsweredOneByOne() async throws {
    let f = try await asking()
    defer { f.w.d.stop() }
    try await f.tell("Bash", .obj(["command": "echo one"]))
    try await f.report("blocked", "Allow tool: bash")
    let first = try await f.wait()
    try await f.tell("Bash", .obj(["command": "echo two"]))   // the first was answered in the terminal
    try await f.report("blocked", "Allow tool: bash")
    #expect(try await f.row()?.summary == "Allow echo two?")
    let second = try await f.wait()
    #expect(try await first.value == nil)
    try #require(try await f.c.call(SessionChoose(id: f.id, answer: "allow", question: "Allow echo two?")))
    #expect(try await second.value == "allow")
}

/// One that nobody answered for ten minutes is told again, as is one that was open when Kelp was updated. It is still
/// the only one.
@Test(arguments: [nil, .pluginDir(env: "FAKE_DIR")] as [HookTransport?])
func aQuestionToldAgainIsAnswered(hooks: HookTransport?) async throws {
    let f = try await asking(hooks: hooks)
    defer { f.w.d.stop() }
    try await f.tell("Bash", .obj(["command": "npm test"]))
    let first = try await f.wait()
    f.w.d.sessions.permissions.answerPermission(f.id, nil)
    #expect(try await first.value == nil)
    try await f.tell("Bash", .obj(["command": "npm test"]))
    let second = try await f.wait()
    try #require(try await f.c.call(SessionChoose(id: f.id, answer: "allow", question: "Allow npm test?")))
    #expect(try await second.value == "allow")
}

/// The agent says it works between two dialogs, or while another of its tools runs: the one told stays.
@Test func workBesideAToldQuestionLeavesItOpen() async throws {
    let f = try await asking()
    defer { f.w.d.stop() }
    try await f.tell("AskUserQuestion", which)
    let waiting = try await f.wait()
    try await f.report("working")
    let row = try await f.row()
    #expect(row?.status == .waiting && row?.choices == ["One", "Two"] && row?.questions?.count == 1)
    try #require(try await f.c.call(SessionChoose(id: f.id, answer: "One", question: "Which?")))
    #expect(try await waiting.value == #"{"Which?":"One"}"#)
}

/// A form in the terminal takes many keys, so none of them ends a told question. Its end is told, also when it never
/// opened.
@Test func aKeyDoesNotEndAToldQuestion() async throws {
    let f = try await asking()
    defer { f.w.d.stop() }
    let ls = try #require(f.w.d.sessions.existing(f.id))
    try await f.tell("AskUserQuestion", which)
    ls.userInput(Data("\r".utf8))
    #expect(try await f.row()?.status == .waiting)
    _ = try await f.c.call(
        "session.hook",
        .obj(["id": .string(f.id), "event": "command", "hook_event_name": "PostToolBatch"]))
    #expect(try await waitFor { try await f.row()?.status == .working })
    try await f.report("blocked", "Trust this folder?")   // one nobody told ends with a key
    ls.userInput(Data("\r".utf8))
    #expect(try await waitFor { try await f.row()?.status == .working })
}
