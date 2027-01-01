import AgentData
import Core
import CoreUsage
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Writes a Claude Code log of priced calls (each 1M input tokens of Sonnet 5.5, $2) made in `cwd` at `calls`.
private func log(_ file: URL, cwd: String, calls: [Date]) throws {
    let iso = ISO8601DateFormatter(), id = file.deletingPathExtension().lastPathComponent
    let lines = calls.enumerated().map { n, at in
        #"{"type":"assistant","cwd":"\#(cwd)","timestamp":"\#(iso.string(from: at))","message":{"id":"\#(id)-\#(n)","model":"claude-sonnet-5-5","usage":{"input_tokens":1000000,"output_tokens":0}}}"#
    }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    // A call older than its file is history a resumed session copied in, and isn't counted: the file is older.
    try FileManager.default.setAttributes([.creationDate: calls[0].addingTimeInterval(-3600)], ofItemAtPath: file.path)
}

/// A project's statistics: by day its commits, chats and cost, and over the last 30 days each chat once, however many
/// days it went on. A subagent's log is its chat's, and another project's chats aren't counted.
@Test func aProjectsDaysCountItsCommitsAndChats() async throws {
    let d = try Daemon(root: tmp()), home = tmp(), path = try makeRepo()
    d.agentUsage.conversations.homes.withLock {
        $0 = (home.appendingPathComponent("projects"), home.appendingPathComponent("sessions"))
    }
    let repo = Repo(name: "app", path: path), work = Worktree(repoId: repo.id, branch: "main", path: path)
    try d.store.save(repo)
    try d.store.save(work)
    let dir = home.appendingPathComponent("projects/-work-app")
    let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(60)
    let ago = { (days: Int) in Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today }
    try log(dir.appendingPathComponent("s1.jsonl"), cwd: path, calls: [ago(1), today])
    try log(dir.appendingPathComponent("s1/subagents/agent-a.jsonl"), cwd: path + "/Sources", calls: [today])
    try log(dir.appendingPathComponent("s2.jsonl"), cwd: path, calls: [today])
    try log(dir.appendingPathComponent("old.jsonl"), cwd: path, calls: [ago(90)])
    try log(dir.appendingPathComponent("other.jsonl"), cwd: "/work/other", calls: [today])
    let data = try await d.handle("usage.project", .obj(["worktreeId": .string(work.id)]), conn: -1)
    let answer = try data.decode(UsageProject.Result.self)
    let name = { (date: Date) in UsageIndex.day(date) }
    #expect(
        answer.days == [
            UsageProject.Day(day: name(ago(90)), commits: 0, chats: 1, cost: 2),
            UsageProject.Day(day: name(ago(1)), commits: 0, chats: 1, cost: 2),
            UsageProject.Day(day: name(today), commits: 1, chats: 2, cost: 6)
        ])
    #expect(answer.commits == 1 && answer.chats == 2)
    #expect(answer.agents == [UsageAgents.Group(name: "claude", cost: 8, tokens: 4_000_000)])
    #expect(answer.since == name(UsageProject.start(of: Date())))
}

/// The year begins on a Monday, 52 weeks before this week's, whatever day the Mac's weeks begin on.
@Test(arguments: [("2026-12-17", "2025-12-15"), ("2026-12-14", "2025-12-15"), ("2026-12-13", "2025-12-08")])
func theYearBeginsOnAMonday(now: String, first: String) throws {
    let style = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
    #expect(UsageIndex.day(UsageProject.start(of: try style.parse(now).addingTimeInterval(43200))) == first)
}
