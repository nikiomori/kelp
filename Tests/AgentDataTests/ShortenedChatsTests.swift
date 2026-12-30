import Core
import Foundation
import Testing

@testable import AgentData

// Conversations that their agent made shorter, by /compact or by itself, as each writes that down.

private let summary = "What was done."

/// A chat in `agent`'s own file: a message, its answer, the summary and a message after it. Of a summary that failed,
/// or isn't over, half is there.
private func shortened(_ agent: String, _ state: String) throws -> URL {
    func line(_ type: String, _ rest: String) -> String {
        "{\"type\":\"\(type)\",\"timestamp\":\"2026-12-24T15:42:16.711Z\",\(rest)}"
    }
    func file(_ path: String, _ lines: [String]) throws -> URL {
        let url = try chatScratch(path)
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        return url
    }
    let isOver = state == "over", text = isOver ? summary : "Half"
    switch agent {
    case "copilot":
        let sizes = #""preCompactionTokens":60010,"postCompactionTokens":1200"#
        let words = #""summaryContent":"<summary>\n\#(text)\n</summary>""#
        let used = #""interactionType":"conversation-agent","inputTokens":60000,"maxPromptTokens":90000"#
        return try file(
            "session-state/id/events.jsonl",
            [
                line("user.message", #""data":{"content":"Fix it"}"#),
                line("assistant.message", #""data":{"content":"I look."}"#),
                line("session.usage_record", #""data":{"usage":{\#(used)}}"#),
                line("session.compaction_complete", #""data":{"success":\#(isOver),\#(sizes),\#(words)}"#),
                line("user.message", #""data":{"content":"Go on"}"#)
            ])
    case "qwen":
        let goOn = "\\n\\nResume the prior task using the summary above. Go on."
        let begins = isOver ? #"<state_snapshot>\n\#(text)\n</state_snapshot>\#(goOn)"# : "Fix it"
        let history = #""compressedHistory":[{"parts":[{"text":"\#(begins)"}]},{"parts":[{"text":"I look."}]}]"#
        let sizes = #""info":{"originalTokenCount":60010,"newTokenCount":1200}"#
        return try file(
            "projects/-p/chats/id.jsonl",
            [
                line("user", #""promptId":"1","message":{"parts":[{"text":"Fix it"}]}"#),
                line("assistant", #""contextWindowSize":90000,"message":{"parts":[{"text":"I look."}]}"#),
                line("system", #""subtype":"chat_compression","systemPayload":{\#(sizes),\#(history)}"#),
                line("user", #""promptId":"2","message":{"parts":[{"text":"Go on"}]}"#)
            ])
    case "kilo":
        let error = state == "failed" ? #","error":{"name":"APIError","data":{"message":"Too long"}}"# : ""
        let ends = isOver ? #","completed":4"# : ""
        let db = try chatDatabase(
            "kilo/kilo.db",
            """
            CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
            CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
            INSERT INTO message VALUES ('m1', 'ses_1', 1, '{"role":"user","summary":{"diffs":[]}}'),
              ('m2', 'ses_1', 2, '{"role":"assistant"}'), ('m3', 'ses_1', 3, '{"role":"user"}'),
              ('m4', 'ses_1', 4, '{"role":"assistant","summary":true,"time":{"created":3\(ends)}\(error)}'),
              ('m5', 'ses_1', 5, '{"role":"user"}');
            INSERT INTO part VALUES ('p1', 'm1', '{"type":"text","text":"Fix it"}'),
              ('p2', 'm2', '{"type":"text","text":"I look."}'), ('p3', 'm3', '{"type":"compaction","auto":true}'),
              ('p4', 'm4', '{"type":"text","text":"\(text)"}'), ('p5', 'm5', '{"type":"text","text":"Go on"}');
            """)
        return try #require(OpenCodeChat.url("ses_1", in: db))
    case "opencode":
        let end =
            switch state {
            case "over": #""status":"completed","summary":"\#(text)""#
            case "failed": #""status":"failed","error":{"type":"compaction.failed","message":"Too long"}"#
            default: #""status":"running""#
            }
        let db = try chatDatabase(
            "opencode/opencode.db",
            """
            CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);
            INSERT INTO session_message VALUES ('m1', 'ses_1', 'user', 1, '{"text":"Fix it"}'),
              ('m2', 'ses_1', 'assistant', 2, '{"content":[{"type":"text","text":"I look."}]}'),
              ('m3', 'ses_1', 'compaction', 3, '{\(end)}'), ('m4', 'ses_1', 'user', 4, '{"text":"Go on"}');
            """)
        return try #require(OpenCodeChat.url("ses_1", in: db))
    default:
        let id = "bf5182b0-49dd-4771-8390-bda060cd8126"
        func row(_ role: String, _ text: String, _ reason: String?, isSummary: Bool = false) -> String {
            let end = reason.map {
                #",{"type":"finish","data":{"reason":"\#($0)","message":"Summarization Error","details":"Too long"}}"#
            }
            let parts = #"[{"type":"text","data":{"text":"\#(text)"}}\#(end ?? "")]"#
            return "('\(id)', '\(role)', '\(parts)', 'glm-5', 1, \(isSummary ? 1 : 0))"
        }
        let own = isOver ? #"\n\n<compaction_info replaced_messages=\"4\">\nIt replaces 4.\n</compaction_info>"# : ""
        let rows = [
            row("user", "Fix it", "stop"), row("assistant", "I look.", "end_turn"),
            row("assistant", text + own, isOver ? "end_turn" : state == "failed" ? "error" : nil, isSummary: true),
            row("user", "Go on", "stop")
        ]
        let db = try chatDatabase(
            "p/.crush/crush.db",
            """
            CREATE TABLE messages (session_id TEXT, role TEXT, parts TEXT, model TEXT, created_at INTEGER,
              is_summary_message INTEGER);
            INSERT INTO messages VALUES \(rows.joined(separator: ", "));
            """)
        return try #require(CrushChat.url(id, in: db))
    }
}

/// The chat says it where it was, with the summary the agent goes on from under it. Nobody said that one.
@Test(arguments: ["copilot", "qwen", "kilo", "opencode", "crush"])
func aConversationMadeShorterSaysSo(agent: String) throws {
    let chat = try readChat(try shortened(agent, "over"))
    #expect(chat.turns.map { $0.note == nil ? $0.text : nil } == ["Fix it", "I look.", nil, "Go on"])
    var expected = ChatNotice(.compacted, more: summary)
    if ["copilot", "qwen"].contains(agent) {
        (expected.before, expected.after) = (60010, 1200)
        #expect(chat.setup?.context == .init(used: 1200, window: 90000))
    }
    #expect(chat.turns[2].note == expected)
}

/// One that failed says why, if the agent does. Until it is over there is nothing of it.
/// `/compress-fast` of Qwen Code's only lets go of old results, without a summary.
@Test(arguments: ["copilot", "qwen", "kilo", "opencode", "crush"], ["failed", "begun"])
func aSummaryThatIsntThereIsntSaid(agent: String, state: String) throws {
    let chat = try readChat(try shortened(agent, state)), notes = chat.turns.compactMap(\.note)
    #expect(chat.turns.filter { $0.note == nil }.map(\.text) == ["Fix it", "I look.", "Go on"])
    switch agent {
    case "qwen": #expect(notes.map(\.kind) == [.compacted] && notes[0].more == nil)
    case "copilot": #expect(notes.isEmpty)
    default:
        #expect(notes.map(\.kind) == (state == "failed" ? [.requestFailed] : []))
        #expect(notes.allSatisfy { $0.text?.hasSuffix("Too long") == true })
    }
}

/// What it is in parts of has their names over them, and not their tags. Other tags are of what was worked on.
@Test func aSummarysPartsHaveHeadings() {
    let parts = """
        <overview>
        The page is slow.
        </overview>
        <work_done>
            <div>

        </work_done>

        <checkpoint_title>A slow page</checkpoint_title>
        """
    #expect(
        ChatLines.compacted(parts, at: .now)["summary"] as? String
            == "Overview\nThe page is slow.\n\nWork done\n    <div>\n\nCheckpoint title\nA slow page")
}

/// How full the context is then shows with the next answer.
@Test func aContextMadeSmallerIsNotTheOldOne() throws {
    func full(_ more: String) throws -> ChatSetup? {
        let db = try chatDatabase(
            "kilo/kilo.db",
            """
            CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
            CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
            INSERT INTO message VALUES ('m1', 'ses_1', 1, '{"role":"assistant","agent":"plan","modelID":"glm-5",
              "providerID":"zai","tokens":{"input":900,"output":100}}')\(more);
            """)
        let list = try chatScratch("kilo/models.json")
        try Data(#"{"zai":{"models":{"glm-5":{"limit":{"context":2000}},"small":{}}}}"#.utf8).write(to: list)
        let caches = list.deletingLastPathComponent().deletingLastPathComponent()
        let url = try #require(OpenCodeChat.url("ses_1", in: db))
        let read = try #require(OpenCodeChat.read(url, count: 1 << 20, slim: true, caches: caches))
        return ConversationTurns.chat(inTail: read.data, cut: false).setup
    }
    #expect(try full("")?.context == .init(used: 1000, window: 2000))
    let after = try full(
        """
        , ('m2', 'ses_1', 2, '{"role":"assistant","summary":true,"agent":"compaction","modelID":"small",
          "providerID":"zai","time":{"created":2,"completed":3},"tokens":{"input":1000,"output":100}}')
        """)
    #expect(after?.context == nil && after?.model == "glm-5" && after?.mode == .plan)
}
