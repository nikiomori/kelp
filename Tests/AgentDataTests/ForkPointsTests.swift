import Foundation
import Testing

@testable import AgentData

private func data(_ lines: [[String: Any]]) throws -> Data {
    var out = Data()
    for line in lines { out += try JSONSerialization.data(withJSONObject: line) + Data("\n".utf8) }
    return out
}

/// Claude Code's entries, each naming the one before it unless `after` says otherwise ("" for none).
private func claude(_ rows: [(id: String, kind: String, text: String, after: String?)]) throws -> Data {
    var last: String?
    return try data(
        rows.map { row in
            var entry: [String: Any] = ["uuid": row.id, "timestamp": "2026-12-22T09:41:00.000Z"]
            let parent = row.after ?? last
            if let parent, !parent.isEmpty { entry["parentUuid"] = parent }
            last = row.id
            switch row.kind {
            case "said": entry["message"] = ["content": [["type": "text", "text": row.text]]]
            case "tool": entry["message"] = ["content": [["type": "tool_use", "name": row.text]]]
            case "result": entry["message"] = ["content": [["type": "tool_result", "content": row.text]]]
            default: entry["message"] = ["content": row.text]
            }
            switch row.kind {
            case "said", "tool": entry["type"] = "assistant"
            case "command":
                entry["type"] = "system"
                entry["subtype"] = "local_command"
            default: entry["type"] = "user"
            }
            if row.kind == "summary" { entry["isCompactSummary"] = true }
            return entry
        })
}

private let rename = "<command-name>/rename</command-name><command-args>Retries (fork)</command-args>"

/// A chat can be forked after each turn that ended, but the last one: Fork Chat goes on from there.
@Test(
    arguments: [
        // newest first, by the entry the answer ended with
        (
            [
                ("u1", "asked", "One", nil), ("t1", "tool", "Read", nil), ("r1", "result", "…", nil),
                ("a1", "said", "Done", nil), ("u2", "asked", "Two", nil), ("a2", "said", "Done", nil),
                ("u3", "asked", "Three", nil), ("a3", "said", "Done", nil)
            ], ["a2 Two", "a1 One"]
        ),
        // one turn, or none
        ([("u1", "asked", "One", nil), ("a1", "said", "Done", nil)], []), ([], []),
        // the last turn is still going
        (
            [
                ("u1", "asked", "One", nil), ("a1", "said", "Done", nil), ("u2", "asked", "Two", nil),
                ("t2", "tool", "Bash", nil)
            ], ["a1 One"]
        ),
        // a turn stopped in the middle of a tool call
        (
            [
                ("u1", "asked", "One", nil), ("a1", "said", "Looking", nil), ("t1", "tool", "Bash", nil),
                ("r1", "asked", "[Request interrupted by user for tool use]", nil), ("u2", "asked", "Two", nil),
                ("a2", "said", "Done", nil), ("u3", "asked", "Three", nil)
            ], ["a2 Two", "r1 One"]
        ),
        // one that was cut off with nothing said of it
        (
            [
                ("u1", "asked", "One", nil), ("t1", "tool", "Bash", nil), ("u2", "asked", "Two", nil),
                ("a2", "said", "Done", nil), ("u3", "asked", "Three", nil)
            ], ["a2 Two"]
        ),
        // /rewind to the first answer, then another way: what was left behind isn't offered
        (
            [
                ("u1", "asked", "One", nil), ("a1", "said", "Done", nil), ("u2", "asked", "Wrong way", nil),
                ("a2", "said", "Done", nil), ("u3", "asked", "Other way", "a1"), ("a3", "said", "Done", nil),
                ("u4", "asked", "Go on", nil), ("a4", "said", "Done", nil)
            ], ["a3 Other way", "a1 One"]
        ),
        // before a compaction there is only its summary
        (
            [
                ("u1", "asked", "One", nil), ("a1", "said", "Done", nil), ("s", "summary", "It continues…", ""),
                ("u2", "asked", "Two", nil), ("a2", "said", "Done", nil), ("u3", "asked", "Three", nil),
                ("a3", "said", "Done", nil)
            ], ["a2 Two"]
        ),
        // a fork's own /rename is no turn: Fork Chat still goes on from the second
        (
            [
                ("u1", "asked", "One", nil), ("a1", "said", "Done", nil), ("u2", "asked", "Two", nil),
                ("a2", "said", "Done", nil), ("c", "asked", rename, nil), ("o", "command", "Renamed", nil)
            ], ["a1 One"]
        )
    ] as [([(String, String, String, String?)], [String])])
func aClaudeChatForksAfterItsFinishedTurns(rows: [(String, String, String, String?)], offers: [String]) throws {
    let points = ForkPoints.claude(tail: try claude(rows.map { (id: $0.0, kind: $0.1, text: $0.2, after: $0.3) }))
    #expect(points.map { "\($0.id) \($0.prompt)" } == offers)
    #expect(points.allSatisfy { $0.at != nil })
}

/// Codex's turns by their own ids, also one it was stopped in, but neither one it died in nor one taken back.
@Test(arguments: [
    (
        ["start 1", "ask One", "done 1", "start 2", "ask Two", "done 2", "start 3", "ask Three", "done 3"],
        ["2 Two", "1 One"]
    ),
    (["start 1", "ask One", "ask And this", "done 1", "start 2", "ask Two"], ["1 One"]),
    (["start 1", "ask One", "start 2", "ask Two", "done 2", "start 3", "ask Three", "done 3"], ["2 Two"]),
    (["start 1", "ask One", "ask And this", "stop 1", "start 2", "ask Two", "stop 2", "start 3"], ["1 One"]),
    (
        ["start 1", "ask One", "done 1", "start 2", "ask Two", "done 2", "back 1", "start 3", "ask Three", "done 3"],
        ["1 One"]
    ),
    (["start 1", "ask One", "done 1"], [])
])
func aCodexChatForksAfterItsFinishedTurns(events: [String], offers: [String]) throws {
    #expect(ForkPoints.codex(tail: try data(codex(events))).map { "\($0.id) \($0.prompt)" } == offers)
}

/// What is sent while Codex works goes into the same turn, which is found by the last of it (`ChatAnswer.holds`): the
/// answer before that isn't the turn's end.
@Test func aCodexTurnIsFoundByTheLastMessageSentIntoIt() throws {
    let events = ["start 1", "ask One", "ask And this", "done 1", "start 2", "ask Two"]
    #expect(ForkPoints.codex(tail: try data(codex(events))).map(\.at) == [JSONL.date("2026-12-22T09:41:02.000Z")])
}

/// Codex's lines, a second apart.
private func codex(_ events: [String]) -> [[String: Any]] {
    events.enumerated().map { index, event -> [String: Any] in
        let (kind, what) = (event.prefix { $0 != " " }, String(event.drop { $0 != " " }.dropFirst()))
        let at = String(format: "2026-12-22T09:%02d:%02d.000Z", 41 + index / 60, index % 60)
        func note(_ payload: [String: Any]) -> [String: Any] {
            ["type": "event_msg", "timestamp": at, "payload": payload]
        }
        switch kind {
        case "start": return note(["type": "task_started", "turn_id": what])
        case "done": return note(["type": "task_complete", "turn_id": what])
        case "stop": return note(["type": "turn_aborted", "turn_id": what, "reason": "interrupted"])
        case "back": return note(["type": "thread_rolled_back", "num_turns": Int(what) ?? 0])
        default:
            let content = [["type": "input_text", "text": what]]
            return [
                "type": "response_item", "timestamp": at,
                "payload": ["type": "message", "role": "user", "content": content] as [String: Any]
            ]
        }
    }
}

/// The other agents copy up to a message, so each turn before one is offered by what the agent calls that message,
/// also a turn it was stopped in. "id parent kind words", with "-" for none.
@Test(
    arguments: [
        (["1 - ask One", "- - say Done", "2 - ask Two", "- - say Done", "3 - ask Three"], ["3 Two", "2 One"]),
        (["1 - ask One", "2 - ask Two", "- - say Done"], ["2 One"]),
        (["1 - ask One", "- - say Done"], []), ([], []),
        // the agent doesn't say what it calls the message
        (["1 - ask One", "- - say Done", "- - ask Two", "3 - ask Three"], ["3 Two"]),
        // a prompt of the agent's own is no turn
        (["1 - ask One", "2 - told Go on with the goal", "3 - ask Two"], ["3 One"]),
        // what the chat left isn't offered, nor in a copy that oh-my-pi took back
        (["a - ask One", "b a say Done", "c b ask Wrong way", "d c say Done", "e b ask Other way"], ["e One"]),
        (["a - ask One", "b a say Done", "c b ask Two", "d c say Done", "e b exit"], []),
        (["a - ask One", "b a say Done", "c b ask Two", "e b exit", "f e ask Other way"], ["f One"])
    ] as [([String], [String])])
func anotherAgentsChatForksBeforeItsNextMessages(lines: [String], offers: [String]) throws {
    let points = ForkPoints.others(try data(others(lines)))
    #expect(points.map { "\($0.id) \($0.prompt)" } == offers && points.allSatisfy { $0.at != nil })
}

private func others(_ lines: [String]) -> [[String: Any]] {
    lines.map { line -> [String: Any] in
        let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
        var entry: [String: Any] = ["type": "message", "timestamp": "2026-12-22T09:41:00.000Z"]
        if parts[0] != "-" { entry["id"] = parts[0] }
        if parts[1] != "-" { entry["parentId"] = parts[1] }
        guard parts[2] != "exit" else { return entry.merging(["type": "custom", "customType": "session_exit"]) { $1 } }
        var message: [String: Any] = ["role": parts[2] == "say" ? "assistant" : "user"]
        message["content"] = [["type": "text", "text": parts[3]]]
        if parts[2] == "told" { message["synthetic"] = true }
        return entry.merging(["message": message]) { $1 }
    }
}

/// However long a chat is, each of its turns but the last is offered, so any message after one can be edited.
@Test func aLongChatForksAfterEachOfItsTurns() throws {
    let turns = 1...40, offers = turns.dropLast().reversed().map(String.init)
    let read = [
        ForkPoints.claude(
            tail: try claude(turns.flatMap { [("u\($0)", "asked", "\($0)", nil), ("a\($0)", "said", "Done", nil)] })),
        ForkPoints.codex(tail: try data(codex(turns.flatMap { ["start \($0)", "ask \($0)", "done \($0)"] }))),
        ForkPoints.others(try data(others(turns.flatMap { ["\($0) - ask \($0)", "- - say Done"] })))
    ]
    for points in read { #expect(points.map(\.prompt) == offers) }
}
