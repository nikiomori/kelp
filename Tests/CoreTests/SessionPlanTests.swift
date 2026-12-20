import Foundation
import Testing

@testable import Core

/// The plan a PreToolUse hook carries: Claude Code's TodoWrite (the step under way in its "doing" words) and Codex's
/// update_plan. An empty list clears the plan; another tool, another event or a step with no words gives none.
@Test(
    arguments: [
        (
            #"{"tool_name":"TodoWrite","tool_input":{"todos":[{"content":"Read the test","status":"completed","activeForm":"Reading the test"},{"content":"Run tests","status":"in_progress","activeForm":"Running tests"},{"content":"Ship it","status":"pending","activeForm":"Shipping it"}]}}"#,
            SessionPlan([.init("Read the test", .done), .init("Running tests", .now), .init("Ship it", .todo)])
        ),
        (
            #"{"tool_name":"TodoWrite","tool_input":{"todos":[{"content":"Run tests","status":"in_progress"},{"content":" ","status":"pending"}]}}"#,
            SessionPlan([.init("Run tests", .now)])
        ),
        (
            #"{"tool_name":"update_plan","tool_input":{"plan":[{"step":"Fix the refresh","status":"completed"},{"step":"Add a test","status":"in_progress"}]}}"#,
            SessionPlan([.init("Fix the refresh", .done), .init("Add a test", .now)])
        ),
        (#"{"tool_name":"TodoWrite","tool_input":{"todos":[]}}"#, SessionPlan([])),
        (#"{"tool_name":"Bash","tool_input":{"command":"npm test"}}"#, nil),
        (#"{"hook_event_name":"PostToolUse","tool_name":"TodoWrite","tool_input":{"todos":[]}}"#, nil)
    ] as [(String, SessionPlan?)])
func aPlanToolSaysThePlan(json: String, plan: SessionPlan?) throws {
    var payload = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    if payload["hook_event_name"] == nil, case .object(var fields) = payload {
        fields["hook_event_name"] = "PreToolUse"
        payload = .object(fields)
    }
    #expect(SessionPlan(hook: payload) == plan)
}
