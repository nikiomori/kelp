import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData

// The goal of a Codex chat: as its database has it, and what its chat shows of it.

private let changed = Date(timeIntervalSince1970: 1_798_000_000)

/// The time goes on for a goal that Codex works on, from when it began with the pauses left out. Each chat of a home
/// has a goal of its own.
@Test(
    arguments: [
        ("active", 90, .init("Uploads survive", since: changed - 90, tokens: 1200)),
        ("paused", 90, .init("Uploads survive", paused: 90, tokens: 1200)),
        ("blocked", 5, .init("Uploads survive", paused: 5, tokens: 1200)), ("complete", 90, nil),
        ("usage_limited", 5, .init("Uploads survive", paused: 5, tokens: 1200))
    ] as [(String, Int, ChatAims.Goal?)])
func codexsGoalIsShownUntilItIsMet(status: String, seconds: Int, shown: ChatAims.Goal?) throws {
    let home = tmp(), codex = try StandInCodex(in: home), other = try StandInCodex(in: home)
    try other.goal("Drafts survive")
    #expect(CodexGoal.open(in: codex.chat) == nil)
    try codex.goal("Uploads survive", status, seconds: seconds, tokens: 1200, at: changed)
    #expect(CodexGoal.open(in: codex.chat)?.aim == shown)
    #expect(CodexGoal.atWork(in: codex.chat) == (status == "active" ? "Uploads survive" : nil))
    #expect((CodexGoal.open(in: codex.chat)?.isLimited == true) == (status == "usage_limited"))
    try codex.goal(nil)
    #expect(CodexGoal.open(in: codex.chat) == nil && CodexGoal.atWork(in: other.chat) == "Drafts survive")
}

/// Codex moves its goals to a database with the next number. The older one may stay.
@Test func theNewestOfCodexsDatabasesHasTheGoal() throws {
    let home = tmp(), older = try StandInCodex(in: home, goals: "goals_9.sqlite")
    try older.goal("Old")
    #expect(CodexGoal.atWork(in: older.chat) == "Old")
    let newer = try StandInCodex(in: home, goals: "goals_10.sqlite")
    #expect(CodexGoal.atWork(in: older.chat) == nil)
    try newer.goal("New")
    #expect(CodexGoal.atWork(in: newer.chat) == "New")
    #expect(CodexGoal.database(beside: home.appendingPathComponent("sessions/2026/12/30/chat.jsonl")) == nil)
}

// Lines of a chat's file.
private func item(_ fields: String) -> String { #"{"type":"response_item","payload":{\#(fields)}}"# }
private func event(_ type: String, _ more: String = "") -> String {
    #"{"type":"event_msg","payload":{"type":"\#(type)"\#(more)}}"#
}
private func said(_ role: String, _ text: String) -> String {
    item(#""type":"message","role":"\#(role)","content":[{"type":"\#(role)_text","text":"\#(text)"}]"#)
}
private func told(_ words: String, _ source: String = "user_goal") -> String {
    said("user", #"<codex_internal_context source=\"\#(source)\">\n\#(words)\n</codex_internal_context>"#)
}
private func stands(_ status: String) -> String {
    event("thread_goal_updated", #","goal":{"objective":"Uploads survive","status":"\#(status)"}"#)
}
/// The model says how the goal went, and Codex answers with how it stands now.
private func updates(_ status: String) -> [String] {
    [
        item(#""type":"function_call","name":"update_goal","namespace":"goals","call_id":"u","arguments":"{}""#),
        item(#""type":"function_call_output","call_id":"u","output":"{\"goal\":{\"status\":\"\#(status)\"}}""#)
    ]
}
// Codex tells its model only the start of a long goal.
private let set = [
    told(#"User set the goal: \"[objective omitted]\"\nUser set goal status: \"active\"."#), stands("active")
]
private let begins = [event("task_started"), told("Continue working toward the active thread goal.", "goal")]
private let ends = event("task_complete")

private let met: [String] =
    set + begins + [said("assistant", "One is left."), ends] + begins + updates("complete")
    + [said("assistant", "All survive."), ends]
private let stuck: [String] = set + begins + updates("blocked") + [said("assistant", "The key is missing."), ends]
private let resumed: [String] =
    set + begins + [
        said("assistant", "One is left."), told(#"User set goal status: \"paused\"."#), stands("paused"),
        event("turn_aborted"), told(#"User set goal status: \"active\"."#), stands("active")
    ] + begins + [said("assistant", "It goes on."), ends]
private let dropped: [String] =
    set + begins + [
        said("assistant", "One is left."), told(#"User set goal status: \"paused\"."#), stands("paused"),
        event("turn_aborted"), told("User cleared the goal.")
    ]

/// The goal stands in the chat as the user typed it, that they took it up again as they would type that, and that it is
/// met after what Codex says of it. How Codex tells its model to go on doesn't, nor what else the user did to the goal:
/// the line over the field shows how it stands.
@Test(arguments: [
    (met, ["agent One is left.", "agent All survive.", "did Goal met"]), (stuck, ["agent The key is missing."]),
    (resumed, ["agent One is left.", "user /goal resume", "agent It goes on."]), (dropped, ["agent One is left."])
])
func theChatShowsCodexsGoal(lines: [String], shown: [String]) {
    let turns = ConversationTurns.chat(inTail: Data(lines.joined(separator: "\n").utf8), cut: false).turns
    #expect(turns.map { "\($0.role.rawValue) \($0.note?.words ?? $0.text)" } == ["user /goal Uploads survive"] + shown)
    #expect(turns.allSatisfy { $0.steps == nil })
}
