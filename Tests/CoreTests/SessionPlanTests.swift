import Foundation
import Testing

@testable import Core

/// A TodoWrite payload with `items` as (content, status, activeForm).
private func todos(_ items: [(String, String, String?)]) -> String {
    let list = items.map { content, status, doing in
        #"{"content":"\#(content)","status":"\#(status)""# + (doing.map { #","activeForm":"\#($0)""# } ?? "") + "}"
    }
    return #"{"tool_name":"TodoWrite","tool_input":{"todos":["# + list.joined(separator: ",") + "]}}"
}

/// An update_plan payload with `steps` as (step, status).
private func codexPlan(_ steps: [(String, String)]) -> String {
    let list = steps.map { #"{"step":"\#($0)","status":"\#($1)"}"# }
    return #"{"tool_name":"update_plan","tool_input":{"plan":["# + list.joined(separator: ",") + "]}}"
}

/// The plan a PreToolUse hook carries: Claude Code's TodoWrite (the step under way in its "doing" words) and Codex's
/// update_plan. An empty list clears the plan; another tool, another event or a step with no words gives none.
@Test(
    arguments: [
        (
            todos([
                ("Read the test", "completed", "Reading the test"), ("Run tests", "in_progress", "Running tests"),
                ("Ship it", "pending", "Shipping it")
            ]),
            SessionPlan([.init("Read the test", .done), .init("Running tests", .now), .init("Ship it", .todo)])
        ),
        (
            todos([("Run tests", "in_progress", nil), (" ", "pending", nil)]),
            SessionPlan([.init("Run tests", .now)])
        ),
        (
            codexPlan([("Fix the refresh", "completed"), ("Add a test", "in_progress")]),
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
