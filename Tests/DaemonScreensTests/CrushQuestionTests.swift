import Agents
import Core
import Foundation
import SQLite3
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Crush's form for its own questions: what is asked comes from its file, and its own keys answer it.

/// The pages of one question: the cursor is on each of its answers, on the row for words of one's own, and in it.
private let limit = (0...3).map { at in
    let rows = ["Three", "Five", at == 3 ? ">" : "> Something else?"].enumerated().map { place, row in
        (place == min(at, 2) ? " ┃ " : "   ") + row
    }
    let keys = at == 3 ? "↑ up • enter select • esc back" : "[ prev tab • ] next tab • ↑ up • ↓ down • enter select"
    return "  ?  Which limit?\n\n" + rows.joined(separator: "\n\n") + "\n\n  ▼ NORMAL   " + keys
}
private let yesNo = [
    "  ?  Delete the old files?\n\n    Yes       No\n\n  ▼ NORMAL   ←/→ switch • enter confirm • y yes • n no"
]
private let name = [
    "  ?  What is it called?\n\n ┃ Type your answer...\n ┃\n\n  ▼ NORMAL   enter submit • ctrl+j newline • esc back"
]
private let ticks = [
    "  ?  What goes in?\n\n ┃ ○ The cause\n\n   ○ The fix\n\n   > Something else?\n\n  ▼ NORMAL   space toggle"
]

/// A stand-in for Crush in a folder with its database, which asks all of these in one call and shows `pages`.
private func crush(_ pages: [String]) async throws -> Asked {
    let script = """
        stty -icanon -echo; at=0; pages=("$@")
        while [ ! -e .crush/crush.db ]; do sleep 0.1; done
        draw() { printf '\\033[2J\\033[H%s' "${pages[$at]}"; }
        printf '\\033]7501;state=blocked:kind=question:app=crush:msg=%s\\007' "$SAYS"; draw
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          printf '%s' "$(printf '%s' "$k" | tr '\\033' 'E')" >> "$KEYS"
          case $at$k in
          0B) at=1; draw ;; 0A) at=2; draw ;; 2RET) at=3; draw ;;
          *RET|0m) printf '\\033[2J\\033[Hgone\\033]7501;state=working\\007' ;;
          esac
        done
        """
    let chat = UUID().uuidString
    let env = [
        "KEYS": tmp().path + "-keys", "SAYS": Data(AgentMenu.crushsQuestion.utf8).base64EncodedString()
    ]
    let a = try await Asked(
        AgentManifest(
            id: "crush", name: "Crush", command: "/bin/bash",
            args: ["-c", script, "crush"] + pages + ["--session", chat], env: env))
    let sent = #"""
        {"questions":[{"type":"single_choice","question":"Which limit?","description":"The server takes three.",
        "choices":[{"label":"Three","description":"What it allows"},{"label":"Five"}]},
        {"type":"yes_no","question":"Delete the old files?"},{"type":"free_text","question":"What is it called?"},
        {"type":"multi_choice","question":"What goes in?","choices":[{"label":"The cause"},{"label":"The fix"}]}]}
        """#
    try crushsFile(in: a.w.root, chat, calls: [("question", sent)])
    a.prompted()
    return a
}

/// Crush's database in `root`: what `chat` called, and what an agent it sent did, with nothing come of it yet.
func crushsFile(
    in root: URL, _ chat: String, calls: [(name: String, input: String)],
    ofItsAgent: [(name: String, input: String)] = []
) throws {
    let folder = root.appendingPathComponent(".crush"), new = folder.appendingPathComponent("new.db")
    try Paths.ensure(folder)
    let agent = "message$$call", all = calls.map { (chat, $0) } + ofItsAgent.map { (agent, $0) }
    let messages = try all.enumerated().map { at, call in
        let data = ["id": "\(at)", "name": call.1.name, "input": call.1.input]
        let parts = try JSONSerialization.data(withJSONObject: [["type": "tool_call", "data": data]])
        return "('\(call.0)', 'assistant', '\(String(decoding: parts, as: UTF8.self))', 'glm-5', \(at), 0)"
    }
    var handle: OpaquePointer?
    try #require(sqlite3_open(new.path, &handle) == SQLITE_OK)
    let sql = """
        CREATE TABLE sessions (id TEXT, parent_session_id TEXT, created_at INT, updated_at INT);
        CREATE TABLE messages (session_id TEXT, role TEXT, parts TEXT, model TEXT, created_at INT,
          is_summary_message INT DEFAULT 0);
        INSERT INTO sessions VALUES ('\(chat)', NULL, 1, 1), ('\(agent)', '\(chat)', 1, 1);
        INSERT INTO messages VALUES \(messages.joined(separator: ", "));
        """
    try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(handle)
    try #require(rename(new.path, folder.appendingPathComponent("crush.db").path) == 0)
}

/// The cursor goes to the answer picked, or round to the row for one's own words, and Return waits until it is there.
/// A yes or no is a click on its button, and the row says that Crush marks No first. A question that only words answer
/// has an empty list of answers.
@Test(
    arguments: [
        (limit, "Which limit?", "Five", false, "E[BRET"), (limit, "Which limit?", "Three", false, "RET"),
        (limit, "Which limit?", "use both", true, "E[ARETuse bothRET"),
        (yesNo, "Delete the old files?", "Yes", false, "E[<0;5;3ME[<0;5;3m"),
        (yesNo, "Delete the old files?", "No", false, "E[<0;15;3ME[<0;15;3m"),
        (name, "What is it called?", "Slots", true, "SlotsRET")
    ] as [([String], String, String, Bool, String)])
func crushsFormIsAnswered(_ pages: [String], question: String, answer: String, own: Bool, pressed: String) async throws
{
    let a = try await crush(pages)
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == question })
    let row = try #require(try await a.row())
    let answers = [limit: ["Three", "Five"], yesNo: ["Yes", "No"], name: []][pages]
    #expect(row.status == .waiting && row.choices == answers && row.choiceAt == [limit: 0, yesNo: 1][pages])
    #expect(row.choiceNotes == (pages == limit ? ["What it allows", ""] : nil))
    #expect(row.asksNote == (pages == limit ? "The server takes three." : nil))
    if own {
        #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: [question: [answer]])))
    } else {
        #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: question)))
    }
    #expect(try await waitFor(10) { a.pressed == pressed })
}

/// Words over a form without a row for them, or longer than Crush takes there, answer nothing: they are a message, and
/// Return on the form would have taken its first answer.
@Test(
    arguments: [
        (yesNo, "Delete the old files?", "use b instead"), (ticks, "What goes in?", "the cause"),
        (limit, "Which limit?", String(repeating: "word ", count: 101))
    ])
func wordsWithNoRowInCrushsFormAnswerNothing(_ pages: [String], question: String, words: String) async throws {
    let a = try await crush(pages)
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == question })
    #expect(try await !a.w.c.call(SessionAnswer(id: a.id, answers: [question: [words]])))
    #expect(try await a.row()?.status == .waiting)
    _ = try await a.w.c.call(SessionWrite(id: a.id, text: "x"))
    #expect(try await waitFor(10) { a.pressed == "x" })   // no key before this one
}
