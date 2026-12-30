import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData

// The goal of a Codex chat, as its database has it.

private let changed = Date(timeIntervalSince1970: 1_798_000_000)

/// The time goes on for a goal that Codex works on, from when it began with the pauses left out. Each chat of a home
/// has a goal of its own.
@Test(
    arguments: [
        ("active", 90, .init("Uploads survive", since: changed - 90, tokens: 1200)),
        ("paused", 90, .init("Uploads survive", paused: 90, tokens: 1200)),
        ("blocked", 5, .init("Uploads survive", paused: 5, tokens: 1200)), ("complete", 90, nil)
    ] as [(String, Int, ChatAims.Goal?)])
func codexsGoalIsShownUntilItIsMet(status: String, seconds: Int, shown: ChatAims.Goal?) throws {
    let home = tmp(), codex = try StandInCodex(in: home), other = try StandInCodex(in: home)
    try other.goal("Drafts survive")
    #expect(CodexGoal.open(in: codex.chat) == nil)
    try codex.goal("Uploads survive", status, seconds: seconds, tokens: 1200, at: changed)
    #expect(CodexGoal.open(in: codex.chat)?.aim == shown)
    #expect(CodexGoal.atWork(in: codex.chat) == (status == "active" ? "Uploads survive" : nil))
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
