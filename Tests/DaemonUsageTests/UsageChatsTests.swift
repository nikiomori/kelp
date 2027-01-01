import AgentData
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Writes a Claude Code conversation of priced calls at `calls` (each 1M input tokens of Sonnet 5.5, $2).
private func conversation(_ dir: URL, _ id: String, prompt: String, calls: [Date]) throws {
    let iso = ISO8601DateFormatter()
    var lines = [
        #"{"type":"user","sessionId":"\#(id)","cwd":"/work/app","timestamp":"\#(iso.string(from: calls[0]))","message":{"role":"user","content":"\#(prompt)"}}"#
    ]
    for (n, at) in calls.enumerated() {
        lines.append(
            #"{"type":"assistant","cwd":"/work/app","timestamp":"\#(iso.string(from: at))","message":{"id":"\#(id)-\#(n)","model":"claude-sonnet-5-5","usage":{"input_tokens":1000000,"output_tokens":0}}}"#
        )
    }
    let file = dir.appendingPathComponent(id + ".jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    // A call older than its file is history a resumed session copied in, and isn't counted: the file is older.
    try FileManager.default.setAttributes([.creationDate: calls[0].addingTimeInterval(-3600)], ofItemAtPath: file.path)
}

/// The span's usage by conversation: each with its title, project and Kelp chat, the most expensive first, and what
/// each used since its agent's week began, over what the agent used in all since then.
@Test func usageListsTheSpansChatsWithTheirWeek() async throws {
    let d = try Daemon(root: tmp()), home = tmp()
    d.agentUsage.conversations.homes.withLock {
        $0 = (home.appendingPathComponent("projects"), home.appendingPathComponent("sessions"))
    }
    let dir = home.appendingPathComponent("projects/-work-app")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(60)
    let daysAgo = { (n: Double) in today.addingTimeInterval(-n * 86400) }
    // s1: three calls today; s2: one today and one five days ago, before the week began (two days ago).
    try conversation(
        dir, "s1", prompt: "Fix the parser", calls: [today, today.addingTimeInterval(20), today.addingTimeInterval(40)])
    try conversation(dir, "s2", prompt: "Write the notes", calls: [daysAgo(5), today])
    try d.store.save(
        Session(cwd: "/work/app", command: "claude", agent: Session.claudeAgent, argv: ["claude", "--session-id", "s1"])
    )
    let week = daysAgo(2).timeIntervalSince1970
    let answer = try await d.handle(
        "usage.agents", .obj(["days": 7, "weeks": .obj(["claude": .double(week)])]), conn: -1)
    // Other agents' default folders may have chats of their own: only Claude's are this test's.
    let chats = try #require(answer["chats"]?.array).filter { $0["agent"]?.string == "claude" }
    #expect(chats.map { $0["id"]?.string } == ["s1", "s2"])   // $6, then $4
    #expect(chats.map { $0["title"]?.string } == ["Fix the parser", "Write the notes"])
    #expect(chats.map { $0["project"]?.string } == ["app", "app"])
    #expect(chats[0]["session"]?.string != nil && chats[1]["session"] == nil)
    #expect(chats.map { $0["weekCost"]?.number } == [6, 2])   // s2's older call is before the week
    #expect(answer["weekCosts"]?.array?.first { $0["name"]?.string == "claude" }?["cost"]?.number == 8)
    // Without weeks asked for, no week figures.
    let plain = try await d.handle("usage.agents", .obj(["days": 7]), conn: -1)
    #expect(plain["weekCosts"] == nil && plain["chats"]?.array?.first?["weekCost"] == nil)
}

/// The span's days split by model, project and chat, as `days` splits them by agent, and a model narrows the answer
/// to what it used.
@Test func usageSplitsTheDaysByModelProjectAndChat() async throws {
    let d = try Daemon(root: tmp()), home = tmp()
    d.agentUsage.conversations.homes.withLock {
        $0 = (home.appendingPathComponent("projects"), home.appendingPathComponent("sessions"))
    }
    let dir = home.appendingPathComponent("projects/-work-app")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(60)
    let yesterday = today.addingTimeInterval(-86400)
    try conversation(dir, "s1", prompt: "Fix the parser", calls: [today, today.addingTimeInterval(20)])
    try conversation(dir, "s2", prompt: "Write the notes", calls: [yesterday, today])
    let day = { (date: Date) in UsageIndex.day(date) }
    let answer = try await d.handle("usage.agents", .obj(["days": 7]), conn: -1)
    func parts(_ key: String) -> [String] {
        (answer["parts"]?[key]?.array ?? []).compactMap { part in
            guard let name = part["name"]?.string, let cost = part["cost"]?.number else { return nil }
            return "\(part["day"]?.string ?? "") \(name) \(Int(cost))"
        }
    }
    #expect(
        parts("models").filter { $0.contains("sonnet") } == [
            "\(day(yesterday)) claude-sonnet-5-5 2", "\(day(today)) claude-sonnet-5-5 6"
        ])
    #expect(parts("projects").filter { $0.hasSuffix("app 2") || $0.hasSuffix("app 6") }.count == 2)
    #expect(
        parts("chats").filter { $0.contains(" s") } == [
            "\(day(yesterday)) s2 2", "\(day(today)) s1 4", "\(day(today)) s2 2"
        ])
    let other = try await d.handle("usage.agents", .obj(["days": 7, "model": "nope"]), conn: -1)
    #expect(other["agents"]?.array?.contains { $0["id"]?.string == "claude" } == false)
    let sonnet = try await d.handle("usage.agents", .obj(["days": 7, "model": "claude-sonnet-5-5"]), conn: -1)
    #expect(sonnet["agents"]?.array?.first { $0["id"]?.string == "claude" }?["cost"]?.number == 8)
    let codex = try await d.handle("usage.agents", .obj(["days": 7, "agent": "codex"]), conn: -1)
    #expect(codex["agents"]?.array?.contains { $0["id"]?.string == "claude" } == false)
}
