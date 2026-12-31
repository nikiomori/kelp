import Foundation
import Testing

@testable import Core

private func said(_ json: String) throws -> JSONValue {
    SessionHook.inClaudesWords(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
}

/// A command of Qwen Code's (0.32) is listed with what it printed and how it ended, as Claude Code's are.
@Test(
    arguments: [
        (
            #""PostToolUse","tool_input":{"command":"ls","is_background":false},"tool_response":{"llmContent":"Directory: (root)\nOutput (stdout and stderr combined): Upload\ntwo\nExecution Error: (none)\nExit Code: 0\nSignal: (none)\n","returnDisplay":"Upload\ntwo"}"#,
            AgentCommand.Outcome.ok, 0, "Upload\ntwo"
        ),
        (
            #""PostToolUse","tool_input":{"command":"ls","is_background":true},"tool_response":{"llmContent":"Background shell started.\nid: bg_fbb70cd2\npid: 5\noutput file: /tmp/o","returnDisplay":"In the background"}"#,
            .background, nil, "In the background"
        ),
        (
            #""PostToolUseFailure","tool_input":{"command":"ls"},"is_interrupt":false,"error":"Directory: (root)\nOutput (stdout and stderr combined): ls: /nowhere: No such file\nExecution Error: (none)\nExit Code: 3\nSignal: (none)\nProcess Group PGID: 7""#,
            .failed, 3, "ls: /nowhere: No such file"
        ),
        (#""PreToolUse","tool_input":{"command":"ls"}"#, nil, nil, nil)
    ] as [(String, AgentCommand.Outcome?, Int?, String?)])
func qwensCommandIsReadAsClaudes(_ rest: String, outcome: AgentCommand.Outcome?, exit: Int?, output: String?) throws {
    let payload = try said(#"{"tool_name":"run_shell_command","tool_use_id":"t","hook_event_name":\#(rest)}"#)
    let command = try #require(AgentCommand(hook: payload))
    #expect(command.command == "ls" && command.outcome == outcome)
    #expect(command.exitCode == exit && command.output == output)
}

/// What its other tools do is said on the row too, and its question is read as one. Another agent's words, and those
/// Kelp's own plugins send, stay theirs.
@Test func anotherAgentsToolsGoByClaudesNames() throws {
    func step(_ tool: String, _ input: String) throws -> SessionStep? {
        SessionStep(
            hook: try said(#"{"hook_event_name":"PreToolUse","tool_name":"\#(tool)","tool_input":\#(input)}"#))
    }
    #expect(try step("read_file", #"{"file_path":"/a/Queue.swift"}"#) == .init(.reading, "Queue.swift"))
    #expect(try step("edit", #"{"file_path":"/a/Queue.swift"}"#) == .init(.editing, "Queue.swift"))
    #expect(try step("grep_search", #"{"pattern":"slot"}"#) == .init(.searching, "slot"))
    #expect(try said(#"{"tool_name":"edit","tool_input":{"details":"a.txt"}}"#)["tool_name"] == "edit")
    #expect(try said(#"{"tool_name":"apply_patch","tool_input":{}}"#)["tool_name"] == "apply_patch")
    let asked = try said(
        #"{"hook_event_name":"PreToolUse","tool_name":"request_user_input","tool_input":{"questions":[{"question":"Which?"}]}}"#
    )
    let question = try #require(SessionHook.notification(of: asked))
    #expect(question["tool_input"]?["questions"]?.array?.first?["question"] == "Which?")
    #expect(SessionHook.notification(of: try said(#"{"hook_event_name":"PreToolUse","tool_name":"Bash"}"#)) == nil)
}

/// What goes on after a turn: Qwen Code's list has only the agents it started, those that are over too.
@Test func qwensAgentsAtWorkAreReadAsClaudes() throws {
    func atWork(_ tasks: String) throws -> [JSONValue]? {
        try said(#"{"hook_event_name":"Stop","background_tasks":[\#(tasks)]}"#)["background_tasks"]?.array
    }
    let qwens = ["completed", "running", "paused"].map { #"{"id":"\#($0)","status":"\#($0)","agent_type":"explore"}"# }
    let read = try #require(try atWork(qwens.joined(separator: ",")))
    #expect(read.map { $0["id"] } == ["running"] && read.map { $0["type"] } == ["subagent"])
    let claudes = #"{"id":"a","type":"subagent","status":"pending","agent_type":"Explore"},{"id":"b","type":"shell"}"#
    #expect(try atWork(claudes)?.map { $0["type"] } == ["subagent", "shell"])
}

/// Claude Code sends an answer's words piece by piece, Qwen Code all of them each time.
@Test func wordsAreReadFromEither() throws {
    let piece = SessionHook.Words(
        hook: try said(#"{"hook_event_name":"MessageDisplay","message_id":"m","index":2,"delta":"the queue"}"#))
    #expect(piece == .init(message: "m", index: 2, text: "the queue"))
    let all = SessionHook.Words(
        hook: try said(
            #"{"hook_event_name":"MessageDisplay","message_id":"m","displayed_text":"I look at","is_final":false}"#))
    #expect(all == .init(message: "m", index: 0, text: "I look at"))
}

/// Hooks of one message start together and may read the same moment, which kelpd takes for one hook sent again. They
/// are told apart, and stay in the order of the clock.
@Test func hooksOfOneMomentAreTold() {
    let first = SessionHook.time(up: 90_000.25, pid: 71_000), second = SessionHook.time(up: 90_000.25, pid: 71_001)
    #expect(first != second && max(first, second) < 90_000.251)
}
