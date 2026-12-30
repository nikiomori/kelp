import Foundation
import Testing

@testable import Core

/// An agent that stopped, asks or ended sends no failed request again.
@Test(arguments: AgentStatus.allCases) func aFailingRequestGoesWithTheWork(status: AgentStatus) {
    var session = Session(cwd: "/", command: "claude", status: .working)
    session.failing = .init(why: "Overloaded")
    session.status = status
    #expect((session.failing != nil) == (status == .working))
}

/// What a PreToolUse hook says the tool does: Claude Code's tools, Droid's and Codex's. A tool without words, another
/// event, or a tool with nothing to name gives no step, and the row says "Working".
@Test(
    arguments: [
        (
            #"{"tool_name":"Bash","tool_input":{"command":"cd web && npm test -- auth"}}"#,
            SessionStep(.running, "npm test -- auth")
        ),
        (#"{"tool_name":"Execute","tool_input":{"command":"make\nmake install"}}"#, SessionStep(.running, "make")),
        (
            #"{"tool_name":"Edit","tool_input":{"file_path":"/repo/src/callback.ts"}}"#,
            SessionStep(.editing, "callback.ts")
        ),
        (
            #"{"tool_name":"NotebookEdit","tool_input":{"notebook_path":"/n/a.ipynb"}}"#,
            SessionStep(.editing, "a.ipynb")
        ),
        (#"{"tool_name":"Write","tool_input":{"file_path":"/repo/NEW.md"}}"#, SessionStep(.writing, "NEW.md")),
        (#"{"tool_name":"Read","tool_input":{"file_path":"/repo/src/auth.ts"}}"#, SessionStep(.reading, "auth.ts")),
        (
            #"{"tool_name":"WebFetch","tool_input":{"url":"https://docs.swift.org/a?b"}}"#,
            SessionStep(.reading, "docs.swift.org")
        ),
        (#"{"tool_name":"Grep","tool_input":{"pattern":"redirect"}}"#, SessionStep(.searching, "redirect")),
        (
            #"{"tool_name":"WebSearch","tool_input":{"query":"swift 6 sendable"}}"#,
            SessionStep(.searching, "swift 6 sendable")
        ),
        (
            #"{"tool_name":"apply_patch","tool_input":{"command":"*** Begin Patch\n*** Update File: src/a.ts\n@@\n*** Add File: src/b.ts\n*** End Patch"}}"#,
            SessionStep(.editing, "a.ts", files: 2)
        ),
        (#"{"tool_name":"TodoWrite","tool_input":{"todos":[]}}"#, nil),
        (#"{"tool_name":"Read","tool_input":{"file_path":""}}"#, nil),
        (#"{"hook_event_name":"PostToolUse","tool_name":"Read","tool_input":{"file_path":"/a"}}"#, nil)
    ] as [(String, SessionStep?)])
func aToolThatStartsSaysWhatItDoes(json: String, step: SessionStep?) throws {
    var payload = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    if payload["hook_event_name"] == nil, case .object(var fields) = payload {
        fields["hook_event_name"] = "PreToolUse"
        payload = .object(fields)
    }
    #expect(SessionStep(hook: payload) == step)
}
