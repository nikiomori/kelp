import AgentData
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// A chat's menu on the phone, and its terminal.

/// A phone renames a chat, marks it unread, and closes it; then its row is gone.
@Test func aPhoneManagesAChat() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let (client, id) = (f.w.c, f.id)
    func record() async throws -> Session? { try await client.call(SessionList()).first { $0.id == id } }
    #expect(try await f.post("rename", .object([:])).status == 400)
    #expect(try await f.post("rename", .object(["title": "Order\nemails"])).status == 204)
    let renamed = try await record()
    #expect(renamed?.title == "Order emails" && renamed?.titleManual == true)
    #expect(try await f.post("read", .null).status == 204)
    #expect(try await f.post("unread", .null).status == 204)
    #expect(try await record()?.unread == true)
    #expect(try await f.post("close", .null).status == 204)
    #expect(try await waitFor(10) { try await f.get("screen").status == 404 }, "a closed chat has no row")
}

/// A phone reads a chat's terminal, once until it changes, and types the keys it lacks into it.
@Test func aPhoneReadsATerminalAndTypesItsKeys() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    #expect(try await f.post("key", .object(["key": "ctrl-c"])).status == 400, "only the keys it is given")
    #expect(try await f.post("reply", .object(["text": "hello there"])).status == 204)
    #expect(try await f.screen(has: "hello there"))
    #expect(try await f.post("key", .object(["key": "up"])).status == 204)
    #expect(
        try await waitFor(10) { try await f.get("screen").body?["text"]?.string?.contains("^[[A") == true },
        "the arrow is typed as a terminal sends it")
    // `cat` may not have said "hello there" back yet, and then the screen changes once more.
    #expect(
        try await waitFor(10) {
            let shown = try await f.get("screen").body
            let again = try await f.get("screen", .object(["seen": shown?["seen"] ?? .null]))
            return again.body == .object(["same": true])
        })
}

/// A run's steps go to the phone with its line: a file by its path in the project, a long command cut, and the newest
/// runs first when they don't all fit.
@Test func aRunsStepsGoToThePhoneWhileTheyFit() {
    typealias Turn = ConversationTurns.Turn
    let long = String(repeating: "x", count: 300)
    var denied = SessionConversation.Step(tool: "Bash", detail: "make", failed: true)
    denied.notRun = .denied
    let turns = [
        Turn(role: .did, text: "Ran 1 command", steps: [.init(tool: "Bash", detail: long)]),
        Turn(role: .agent, text: "Built."),
        Turn(
            role: .did, text: "Read 1 file, edited 1 file",
            steps: [
                .init(tool: "Read", detail: "/p/src/a.swift"), .init(tool: "Edit", detail: "/q/b.swift", failed: true),
                denied
            ])
    ]
    let newest: JSONValue = .array([
        .object(["tool": "Read", "detail": "src/a.swift"]),
        .object(["tool": "Edit", "detail": "/q/b.swift", "failed": .bool(true)]),
        .object(["tool": "Bash", "detail": "make", "failed": .bool(true), "notRun": "denied"])
    ])
    let all = PhoneBridge.shown(turns, in: "/p")
    #expect(all.map { $0["text"]?.string } == turns.map(\.text), "in their order")
    #expect(all[0]["steps"]?.array?.first?["detail"]?.string?.count == 200)
    #expect(all[1]["steps"] == nil && all[2]["steps"] == newest)
    let few = PhoneBridge.shown(turns, in: "/p", room: 150)
    #expect(few[0]["steps"] == nil && few[0]["text"] == "Ran 1 command" && few[2]["steps"] == newest)
}

/// While the agent asks whether it may run a command, the phone doesn't say that it ran.
@Test func aCommandThatIsAskedForHasntRunOnThePhone() async throws {
    let (d, _, root) = try daemon()
    defer { d.stop() }
    let file = tmp().appendingPathComponent("asks.jsonl")
    let call = #"{"type":"toolCall","id":"m","name":"bash","arguments":{"command":"make"}}"#
    try Data((#"{"type":"message","message":{"role":"assistant","content":[\#(call)]}}"# + "\n").utf8).write(to: file)
    for (status, kind) in [(AgentStatus.waiting, "wantsRun"), (.working, "ran")] {
        let session = Session(
            cwd: root.path, command: "omp", agent: "omp", status: status, argv: ["omp", "--resume", file.path])
        let line = await d.sessions.phone.conversationFields(of: session)["turns"]?.array?.last
        #expect(line?["deeds"] == .array([.object(["kind": .string(kind), "count": .int(1)])]))
    }
}
