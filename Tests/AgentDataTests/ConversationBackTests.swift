import Core
import Foundation
import Testing

@testable import AgentData

// What a conversation left behind stays in its file, and isn't in the chat.

private func at(_ second: Int) -> String { String(format: "2026-12-28T10:%02d:%02d.000Z", second / 60, second % 60) }
private func parts(_ line: String) -> (id: String, parent: Any, kind: String, words: String) {
    let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
    return (parts[0], parts[1] == "-" ? NSNull() : parts[1], parts[2], parts.count > 3 ? parts[3] : "")
}
private func data(_ lines: [[String: Any]]) -> Data { ChatLines.data(lines) }

/// "id parent kind words", as Claude Code has it in its file. "-" is no parent.
private func claude(_ line: String, _ second: Int) -> [String: Any] {
    let (id, parent, kind, words) = parts(line)
    var entry: [String: Any] = ["uuid": id, "parentUuid": parent, "timestamp": at(second)]
    func said(_ type: String, _ content: Any) { (entry["type"], entry["message"]) = (type, ["content": content]) }
    switch kind {
    case "ask": said("user", words)
    case "told": said("user", "<task-notification>1</task-notification>")
    case "say": said("assistant", [["type": "text", "text": words]])
    case "run": said("assistant", [["type": "tool_use", "id": id, "name": "Bash", "input": ["command": "make"]]])
    case "result": said("user", [["type": "tool_result", "tool_use_id": words, "content": "ok"]])
    default:
        entry["type"] = "attachment"
        entry["attachment"] = ["type": "queued_command", "commandMode": kind, "prompt": words]
    }
    return entry
}

/// The same as pi has it.
private func pi(_ line: String, _ second: Int) -> [String: Any] {
    let (id, parent, kind, words) = parts(line)
    let entry: [String: Any] = ["id": id, "parentId": parent, "timestamp": at(second)]
    let roles = ["ask": "user", "say": "assistant"]
    guard let role = roles[kind] else { return entry.merging(["type": kind, "customType": words]) { $1 } }
    let message: [String: Any] = ["role": role, "content": [["type": "text", "text": words]]]
    return entry.merging(["type": "message", "message": message]) { $1 }
}

@Test(arguments: [
    // Stopped before a word, and sent again otherwise: the first message of a chat has no entry before it.
    (["a - ask Look", "b a note", "c - ask Look again", "d c say Fine"], ["Look again", "Fine"]),
    // A /rewind past an answer and its steps, and past steps no words came after.
    (
        [
            "a - ask Look", "b a say Fine", "c b ask Do it", "d c run", "e d result d", "f e say Done",
            "g b ask Do that", "h g say OK"
        ], ["Look", "Fine", "Do that", "OK"]
    ),
    (["a - ask Look", "b a run", "c - ask Look again", "d c say Fine"], ["Look again", "Fine"]),
    // What others tell the agent begins a branch as well.
    (["a - ask Look", "b a say Fine", "c b ask Do it", "d b told", "e d say OK"], ["Look", "Fine\n\nOK"]),
    // Results name the calls they are of, and a message sent amid them stays.
    (
        [
            "a - ask Look", "b a run", "c b run", "d b result b", "e d prompt Also this", "f c result c",
            "g f say Fine"
        ], ["Look", "Ran 2 commands", "Also this", "Fine"]
    ),
    (
        ["a - ask Look", "b a run", "c b prompt Also this", "d b result b", "e d ask Go on"],
        ["Look", "Ran 1 command", "Also this", "Go on"]
    ),
    // One before what is read: nothing tells how far it goes back.
    (["b a say Fine", "c b ask Do it", "d x ask Do that"], ["Fine", "Do it", "Do that"])
])
func whatClaudeCodeLeftBehindIsNotInTheChat(lines: [String], shown: [String]) {
    let data = data(lines.enumerated().map { claude($1, $0) })
    #expect(ConversationTurns.chat(inTail: data, cut: false).turns.map(\.text) == shown)
    #expect(ConversationTurns.last(inTail: data).map(\.text) == shown)
}

@Test(arguments: [
    (["a - ask Look", "b a say Fine", "c b ask Do it", "d b ask Do that"], ["Look", "Fine", "Do that"]),
    // oh-my-pi goes back with an entry of its own, pi with a summary of what it left.
    (["m - model_change", "a m ask Look", "b m custom", "c b ask Look again"], ["Look again"]),
    (
        ["a - ask Look", "b a say Fine", "c b ask Do it", "d c say Done", "e b branch_summary", "f e ask Do that"],
        ["Look", "Fine", "Do that"]
    ),
    // A copy that oh-my-pi took back holds the turns after too, and says so only as it ends.
    (["a - ask Look", "b a say Fine", "c b ask Do it", "d c say Done", "e b custom session_exit"], ["Look", "Fine"]),
    // One beside the conversation takes nothing back.
    (
        ["a - ask Look", "b a say Fine", "c b ask Do it", "d b model_usage", "e c say Done"],
        ["Look", "Fine", "Do it", "Done"]
    )
])
func whatPiLeftBehindIsNotInTheChat(lines: [String], shown: [String]) {
    let data = data(lines.enumerated().map { pi($1, $0) })
    #expect(ConversationTurns.chat(inTail: data, cut: false).turns.map(\.text) == shown)
}

/// Codex takes back turns by their number. What is sent while it works belongs to the same turn.
@Test(arguments: [
    (["start", "One", "start", "Two", "And this", "back 1", "start", "Three"], ["One", "Three"]),
    (["start", "One", "start", "Two", "back 9", "start", "Three"], ["Three"]),
    (["start", "One", "back 0", "back -1", "start", "Two"], ["One", "Two"])
])
func theTurnsCodexTookBackAreNotInTheChat(events: [String], shown: [String]) {
    let lines = events.map { event -> [String: Any] in
        var (type, payload): (String, [String: Any]) = ("event_msg", ["type": "task_started"])
        if event.hasPrefix("back ") {
            payload = ["type": "thread_rolled_back", "num_turns": Int(event.dropFirst(5)) ?? 0]
        } else if event != "start" {
            type = "response_item"
            payload = ["type": "message", "role": "user", "content": [["type": "input_text", "text": event]]]
        }
        return ["type": type, "timestamp": at(1), "payload": payload]
    }
    #expect(ConversationTurns.chat(inTail: data(lines), cut: false).turns.map(\.text) == shown)
}

/// Qwen Code says where it goes on from.
@Test func whatQwenLeftBehindIsNotInTheChat() throws {
    func line(_ id: String, _ parent: Any, _ type: String, _ words: String) -> [String: Any] {
        let own: [String: Any] = ["uuid": id, "parentUuid": parent, "type": type, "timestamp": at(1)]
        return own.merging(type == "system" ? ["subtype": words] : ["message": ["parts": [["text": words]]]]) { $1 }
    }
    let first = [
        line("a", NSNull(), "user", "Look"), line("b", "a", "assistant", "Fine"), line("c", "b", "user", "Do it"),
        line("d", "c", "assistant", "Done"), line("e", "b", "system", "rewind"), line("f", "e", "user", "Do that")
    ]
    let all = first + [line("g", NSNull(), "system", "rewind"), line("h", "g", "user", "Anew")]
    let again = all + [line("i", "d", "system", "rewind"), line("j", "i", "user", "And more")]   // to one it left
    for (lines, shown) in [(first, ["Look", "Fine", "Do that"]), (all, ["Anew"]), (again, ["Anew", "And more"])] {
        let url = try chatScratch("projects/-p/chats/id.jsonl")
        try data(lines).write(to: url)
        let chat = try #require(ChatReadings().chat(in: url, limit: 64 << 10))
        #expect(chat.turns.map(\.text) == shown)
    }
}

/// A message taken back leaves the chat that shows it, once the next one is sent.
@Test func theChatReadOnLeavesItBehindToo() throws {
    let url = try chatScratch("id.jsonl"), chats = ChatReadings()
    let lines = ["a - ask Look", "b - ask Look again"].enumerated().map { data([claude($1, $0)]) }
    try lines[0].write(to: url)
    #expect(chats.chat(in: url, limit: 64 << 10)?.turns.map(\.text) == ["Look"])
    try (lines[0] + lines[1]).write(to: url)
    #expect(chats.chat(in: url, limit: 64 << 10)?.turns.map(\.text) == ["Look again"])
}

/// Claude Code opens a chat whose turn was cut off with an answer that is none. Its terminal hides that, and the turn
/// didn't last until then.
@Test func anAnswerThatIsNoneIsNotSaid() throws {
    let lines = ["a - ask Look", "b a say Half"].enumerated().map { claude($1, $0) }
    let data = data(lines + [claude("d b say No response requested.", 3000), claude("e d ask Go on", 3001)])
    let turns = ConversationTurns.chat(inTail: data, cut: false).turns
    #expect(turns.map(\.text) == ["Look", "Half", "Go on"])
    #expect(turns[1].ended == JSONL.date(at(1)))
    #expect(ClaudeHistory.lastReply(tail: data) == "Half")
}
