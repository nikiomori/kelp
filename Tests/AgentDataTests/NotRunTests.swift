import Core
import Foundation
import Testing

@testable import AgentData

// A call the user said no to, and one its agent then left out, never ran: it is told from what went wrong by the marks
// each program writes, never by what a command printed. The agents with files of another kind have this in their tests.

/// Reads a chat whose steps never ran for these reasons, or did, and failed. None of them touched a file.
func expectNotRun(_ url: URL, _ why: [WorkLog.NotRun?]) throws {
    let turns = try readChat(url).turns, steps = turns.filter { $0.role == .did }.flatMap { $0.steps ?? [] }
    #expect(steps.map(\.notRun) == why)
    #expect(steps.allSatisfy { $0.failed == true } && turns.allSatisfy { $0.files?.isEmpty != false })
}

private let own = "touch: /x: Permission denied"

private func claude(_ words: String, _ marks: String) -> [String] {
    let sent = #"{"file_path":"/p/a.swift","old_string":"two","new_string":"2"}"#
    return [
        #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"Edit","input":\#(sent)}]}}"#,
        #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"a","is_error":true,"#
            + #""content":"\#(words)"}]},"toolUseResult":"User rejected tool use"\#(marks)}"#
    ]
}

private func codex(_ call: String, _ item: String?, _ output: String = "aborted by user") -> [String] {
    [
        #"{"type":"response_item","payload":{\#(call),"call_id":"a"}}"#,
        item.map { #"{"type":"event_msg","payload":{"type":"item_completed","item":{\#($0)}}}"# },
        #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"a","output":"\#(output)"}}"#
    ].compactMap { $0 }
}
private let codexRuns = #""type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"touch b\"}""#
private let codexPatch = #"*** Begin Patch\n*** Update File: /p/a.swift\n@@\n-two\n+2\n*** End Patch"#
private let codexEdits = #""type":"custom_tool_call","name":"apply_patch","input":"\#(codexPatch)""#
private let codexSends =
    #""type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"apply_patch <<'E'\\n"#
    + codexPatch.replacingOccurrences(of: #"\n"#, with: #"\\n"#) + #"\\nE\"}""#
private func codexScript(_ body: String) -> String { #""type":"custom_tool_call","name":"exec","input":"\#(body)""# }
private let codexScriptRuns = codexScript(#"await tools.exec_command({\"cmd\": \"touch b\"})"#)
private let codexScriptEdits = codexScript("await tools.apply_patch(`\(codexPatch)`)")
private let shell = #""type":"CommandExecution","command":["/bin/zsh","-lc","touch b"],"status":"declined""#

private func omp(_ words: String) -> [String] {
    [
        #"{"type":"message","message":{"role":"assistant","content":[{"type":"toolCall","id":"a","name":"write","#
            + #""arguments":{"path":"/p/a.swift","content":"x"}}]}}"#,
        #"{"type":"message","message":{"role":"toolResult","toolCallId":"a","toolName":"write","isError":true,"#
            + #""content":[{"type":"text","text":"\#(words)"}]}}"#
    ]
}

private func grok(_ words: String, _ marks: String) -> [String] {
    func update(_ rest: String) -> String {
        #"{"method":"session/update","params":{"update":{"toolCallId":"a",\#(rest)}}}"#
    }
    return [
        update(
            #""sessionUpdate":"tool_call","rawInput":{"command":"touch b"},"#
                + #""_meta":{"x.ai/tool":{"name":"run_terminal_command"}}"#),
        update(
            #""sessionUpdate":"tool_call_update","status":"failed","content":[{"type":"content","content":"#
                + #"{"type":"text","text":"\#(words)"}}]\#(marks)"#)
    ]
}

private func qwen(_ words: String, _ marks: String) -> [String] {
    let time = #""timestamp":"2026-12-30T12:00:00.000Z""#
    return [
        #"{"type":"assistant",\#(time),"message":{"parts":[{"functionCall":{"id":"a","name":"run_shell_command","#
            + #""args":{"command":"touch b"}}}]}}"#,
        #"{"type":"tool_result",\#(time),"message":{"parts":[{"functionResponse":{"id":"a","response":"#
            + #"{"error":"\#(words)"}}}]},"toolCallResult":{"callId":"a",\#(marks)}}"#
    ]
}

private func copilot(_ answer: String?, _ words: String, code: String) -> [String] {
    let time = #""timestamp":"2026-12-30T12:00:00.000Z""#
    return [
        #"{"type":"assistant.message","data":{"toolRequests":[{"toolCallId":"a","name":"bash","#
            + #""arguments":{"command":"touch b"}}]},\#(time)}"#,
        answer.map { #"{"type":"permission.completed","data":{"toolCallId":"a",\#($0)},\#(time)}"# },
        #"{"type":"tool.execution_complete","data":{"toolCallId":"a","success":false,"error":{"message":"\#(words)","#
            + #""code":"\#(code)"}},\#(time)}"#
    ].compactMap { $0 }
}

private let chats: [(agent: String, path: String, lines: [String], why: WorkLog.NotRun?)] = [
    ("Claude Code", "c.jsonl", claude("The user doesn't want it", #","toolDenialKind":"user-rejected""#), .denied),
    (
        "Claude Code, no in Kelp", "c.jsonl", claude("Denied in Kelp", #","toolDenialKind":"permission-rule""#),
        .denied
    ),
    (
        "Claude Code, the next", "c.jsonl",
        claude("[Tool call skipped: the turn paused before it ran.]", #","toolDenialKind":"cancelled""#), .skipped
    ),
    ("Claude Code, cut off", "c.jsonl", claude("It may have run in part", #","toolDenialKind":"cancelled""#), nil),
    (
        "Claude Code, stopped as it ran", "c.jsonl",
        claude("Stopped", #","toolDenialKind":"user-rejected","toolCallEnded":"stopped_during_run""#), nil
    ),
    ("Claude Code, a rule", "c.jsonl", claude("Denied by a rule", #","toolDenialKind":"permission-rule""#), nil),
    ("Claude Code, failed", "c.jsonl", claude(own, ""), nil),
    ("Codex", "c.jsonl", codex(codexRuns, shell + #","id":"a""#), .denied),
    ("Codex, an edit", "c.jsonl", codex(codexEdits, nil, #"Wall time: 7.2 seconds\naborted by user"#), .denied),
    ("Codex, an edit through its shell", "c.jsonl", codex(codexSends, nil), .denied),
    ("Codex, in a script", "c.jsonl", codex(codexScriptRuns, shell + #","id":"exec-1""#), .denied),
    (
        "Codex, an edit in a script", "c.jsonl",
        codex(codexScriptEdits, nil, "aborted by user after 1.6s"), .denied
    ),
    ("Codex, failed", "c.jsonl", codex(codexRuns, nil, #"Process exited with code 1\nOutput:\n\#(own)"#), nil),
    ("oh-my-pi", "c.jsonl", omp("Tool call denied by user: write"), .denied),
    ("oh-my-pi, no in Kelp", "c.jsonl", omp("Tool call denied by extension: write"), .denied),
    ("oh-my-pi, failed", "c.jsonl", omp(#"Tool call denied by user: write\n\#(own)"#), nil),
    ("Grok", "sessions/%2Fp/id/updates.jsonl", grok("No", #","_meta":{"toolNotRun":"rejected"}"#), .denied),
    ("Grok, the next", "sessions/%2Fp/id/updates.jsonl", grok("No", #","_meta":{"toolNotRun":"cancelled"}"#), .skipped),
    ("Grok, failed", "sessions/%2Fp/id/updates.jsonl", grok("User rejected the execution\\n" + own, ""), nil),
    (
        "Qwen Code", "projects/-p/chats/id.jsonl",
        qwen("User did not allow tool call", #""status":"cancelled","executionStatus":"not_started""#), .denied
    ),
    (
        "Qwen Code, the next", "projects/-p/chats/id.jsonl",
        qwen("Tool call cancelled by user.", #""status":"cancelled","executionStatus":"not_started""#), .skipped
    ),
    (
        "Qwen Code, stopped as it ran", "projects/-p/chats/id.jsonl",
        qwen("Stopped", #""status":"cancelled","executionStatus":"cancelled""#), nil
    ),
    ("Qwen Code, failed", "projects/-p/chats/id.jsonl", qwen(own, #""status":"error""#), nil),
    (
        "Copilot", "session-state/id/events.jsonl",
        copilot(
            #""result":{"kind":"denied-interactively-by-user"},"decisionSource":"human_response""#, "Do it so",
            code: "denied"), .denied
    ),
    (
        "Copilot, its agent", "session-state/id/events.jsonl",
        copilot(nil, "The user rejected a tool call this agent made", code: "rejected"), .denied
    ),
    (
        "Copilot, the next", "session-state/id/events.jsonl",
        copilot(#""result":{"kind":"cancelled"}"#, "Not run", code: "denied"), .skipped
    ),
    (
        "Copilot, a check", "session-state/id/events.jsonl",
        copilot(
            #""result":{"kind":"denied-interactively-by-user"},"decisionSource":"assistant""#, "No", code: "denied"),
        nil
    ),
    (
        "Copilot, failed", "session-state/id/events.jsonl",
        copilot(#""result":{"kind":"approved"},"decisionSource":"human_response""#, own, code: "failure"), nil
    )
]

/// Codex says of a patch that it is in, and it stays a change when the script that made it is stopped later.
@Test func aCodexPatchThatIsInStaysAChange() throws {
    let url = try chatScratch("c.jsonl"), item = #""type":"FileChange","id":"exec-1","changes":{"/p/a.swift":{}}"#
    let lines = codex(codexScriptEdits, item, "aborted by user after 40.0s")
    try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
    let run = try #require(try readChat(url).turns.first)
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(run.steps?.map(\.failed) == [nil] && run.steps?.map(\.notRun) == [nil])
}

@Test(arguments: chats)
func whatNeverRanIsToldFromWhatFailed(
    agent: String, path: String, lines: [String], why: WorkLog.NotRun?
) throws {
    let url = try chatScratch(path)
    try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
    try expectNotRun(url, [why])
}
