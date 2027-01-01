import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What a narrow window cuts of a question on its screen. Grok draws these.

private let edit = """
      ┃
      ┃  ›  Allow Edit to /private/tmp/…
      ┃
      ┃  2 (○) Yes, allow edits in
      ┃        uploads/ and memory for
      ┃        this session
      ┃  3 (●) Yes
      ┃  4 (○) No, reject (type to add f
      ┃    (○) Yes, and don't ask again
      ┃        for anything
      ┃        (always-approve mode)
      ┃
    """
private let question = """
      ┃
      ┃  What should happen to a file
      ┃  that keeps failing?
      ┃
      ┃  1 (○) Keep it in the queue and
      ┃        try it again
      ┃        The line may be back
      ┃  2 (○) Drop it and tell w…  The…
      ┃  3 (○) Ask each time        A…
      ┃  z (○) Type your answer here
      ┃
    """

/// Its report has all of what a dialog asks about, so the card has the answers, each whole, and they are given.
@Test func whatADialogCutsIsInItsReport() async throws {
    let said = "Allow Edit to /private/tmp/uploads/notes.txt?"
    let a = try await Asked(asker("asker", edit, reports: blocked(said), ends: "3"))
    defer { a.w.d.stop() }
    let answers = [
        "Yes, allow edits in uploads/ and memory for this session", "Yes", "No, reject",
        "Yes, and don't ask again for anything (always-approve mode)"
    ]
    try #require(try await waitFor(15) { try await a.row()?.choices == answers })
    let row = try #require(try await a.row())
    #expect(row.summary == said && row.asksNote == nil && row.choiceKeys == ["2", "3", "4", ""])
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes", question: said)))
    #expect(try await waitFor(10) { a.pressed == "3;" })
}

/// The answers of a question of its own are in its chat's file.
@Test func whatAQuestionCutsIsInTheChatsFile() async throws {
    let asks = "What should happen to a file that keeps failing?"
    let whole =
        [
            "Keep it in the queue and try it again": "The line may be back",
            "Drop it and tell which file it was": "The user adds it again", "Ask each time": "A sheet for each"
        ] as KeyValuePairs
    let file = tmp().appendingPathComponent("updates.jsonl")
    let options = whole.map { JSONValue.obj(["label": .string($0.key), "description": .string($0.value)]) }
    let form = JSONValue.obj(["question": .string(asks), "options": .array(options)])
    let call = JSONValue.obj([
        "sessionUpdate": "tool_call", "toolCallId": "a", "title": "ask_user_question",
        "rawInput": .obj(["questions": .array([form])])
    ])
    let line = JSONValue.obj([
        "timestamp": 1, "method": "session/update", "params": .obj(["sessionId": "s", "update": call])
    ])
    try (JSONEncoder().encode(line) + Data("\n".utf8)).write(to: file)
    let agent = asker("grok", question, reports: blocked(asks, kind: "question"), ends: "2")
    var callbacks = LiveSession.Callbacks()
    callbacks.chatFile = { _ in file }
    let live = try LiveSession(
        record: Session(cwd: "/tmp", command: agent.command, agent: agent.id), manifest: agent,
        argv: [agent.command] + agent.args, env: agent.env, historyDir: tmp(), cols: 40, rows: 30,
        callbacks: callbacks)
    live.start()
    defer { _ = live.discard() }
    func looks() -> Session {
        live.readDialog()
        return live.snapshot
    }
    #expect(try await waitFor(15) { looks().choices == whole.map(\.key) }, "\(live.snapshot.choices ?? [])")
    #expect(live.snapshot.choiceNotes == whole.map(\.value))
    #expect(live.pick(whole[1].key, to: asks, menuID: nil) != nil)
    #expect(
        try await waitFor(10) { FileManager.default.contents(atPath: agent.env["KEYS"] ?? "") == Data("2;".utf8) })
}
