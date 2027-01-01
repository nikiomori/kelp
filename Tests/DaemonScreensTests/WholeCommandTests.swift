import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

private func asks(_ id: String, _ tool: String, _ input: [String: JSONValue]) -> JSONValue {
    .obj([
        "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
        "notification": .obj([
            "notification_type": "permission_request", "tool_name": .string(tool), "tool_input": .object(input)
        ])
    ])
}

/// A command of several lines is allowed from a card that showed all of it, and from nothing that showed less or other
/// words. What was allowed stays in the chat.
@Test func aCommandOfSeveralLinesIsAllowedOnceShownWhole() async throws {
    let w = try daemon(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let c = w.c, id = try await c.call(SessionCreate(cwd: w.root.path, agent: "claude-like")).id
    func row() async throws -> Session? { try await c.call(SessionList()).first { $0.id == id } }
    let command = "cd app\nswift test"
    _ = try await c.call("session.hook", asks(id, "Bash", ["command": .string(command)]))
    #expect(try await waitFor { try await row()?.asksWhole == command })
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    let question = "Allow cd app …?"
    for whole in [nil, "cd app\nmake"] {
        #expect(try await !c.call(SessionChoose(id: id, answer: "allow", question: question, whole: whole)))
    }
    #expect(try await c.call(SessionChoose(id: id, answer: "allow", question: question, whole: command)))
    #expect(try await waiting.value == "allow")
    let live = try #require(w.d.sessions.existing(id))
    #expect(live.state.withLock { $0.kept.permissions.map(\.what) } == [command])
    _ = try await c.call("session.hook", .obj(["id": .string(id), "event": "working"]))
    #expect(try await waitFor { try await row()?.asksWhole == nil })
}

/// A no to oh-my-pi's plan is Esc in its terminal, which closes the review. Its hook isn't answered. One given to the
/// plan before this one closes nothing.
@Test func aNoToOhMyPisPlanIsEsc() async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: "omp", name: "Agent", command: "/bin/bash",
            args: [
                "-c", "stty -icanon -echo; echo ready; IFS= read -rsn1 k; [[ $k == $'\\e' ]] && echo ESCAPED; sleep 30"
            ])
    ])
    defer { w.d.stop() }
    let c = w.c, id = try await c.call(SessionCreate(cwd: w.root.path, agent: "omp")).id
    #expect(try await waitFor(5) { try await c.call(SessionRead(id: id)).contains("ready") })
    _ = try await c.call("session.hook", asks(id, PlanAsk.tool, [:]))
    #expect(try await waitFor { try await c.call(SessionList()).first { $0.id == id }?.summary == PlanAsk.question })
    let late = SessionChoose(id: id, answer: "deny", question: PlanAsk.question, questionId: UUID().uuidString)
    #expect(try await !c.call(late))
    #expect(try await c.call(SessionChoose(id: id, answer: "deny", question: PlanAsk.question)))
    #expect(try await waitFor(5) { try await c.call(SessionRead(id: id)).contains("ESCAPED") })
}

/// Each line stands over the work it was asked in, or over what comes next where the agent writes a call down only once
/// it is allowed. One older than what was read is left out. What the agent's program said comes after all that was there.
@Test func whatWasAllowedStandsOverIt() {
    func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }
    var chat = SessionConversation.Conversation(
        turns: [
            .init(id: "a", role: .user, text: "Go", at: at(10)), .init(id: "b", role: .did, text: "Ran 1", at: at(20)),
            .init(id: "c", role: .agent, text: "Done", at: at(40)),
            .init(id: "d", role: .did, text: "Ran 1", at: at(60))
        ], more: false, known: true)
    chat.add([
        .init(at: at(5), what: "Allow ls?", denied: false), .init(at: at(25), what: "Allow make?", denied: true),
        .init(at: at(26), what: "a\nb", denied: false), .init(at: at(50), what: "Allow rm?", denied: false),
        .init(at: at(70), what: "Nothing to compact", denied: nil)
    ])
    #expect(
        chat.turns.map(\.note) == [
            nil, ChatNotice(.denied, "Allow make?"), ChatNotice(.allowed, "a …", more: "a\nb"), nil, nil,
            ChatNotice(.allowed, "Allow rm?"), nil, ChatNotice(.said, "Nothing to compact")
        ])
}
