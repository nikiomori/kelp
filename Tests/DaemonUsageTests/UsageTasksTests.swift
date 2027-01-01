import Core
import CoreUsage
import Foundation
import GitKit
import Testing

@testable import AgentData
@testable import Daemon
@testable import DaemonTestKit

/// Writes a Claude Code log of priced calls ($2 each), each made at a time on a branch; every call ends a turn.
private func log(_ file: URL, cwd: String, _ calls: [(at: Date, branch: String)]) throws {
    let iso = ISO8601DateFormatter(), id = file.deletingPathExtension().lastPathComponent
    let lines = calls.enumerated().map { n, call in
        #"{"type":"assistant","cwd":"\#(cwd)","gitBranch":"\#(call.branch)","timestamp":"\#(iso.string(from: call.at))","message":{"id":"\#(id)-\#(n)","model":"claude-sonnet-5-5","stop_reason":"end_turn","usage":{"input_tokens":1000000,"output_tokens":0}}}"#
    }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    // A call older than its file is history a resumed session copied in, and isn't counted: the file is older.
    try FileManager.default.setAttributes(
        [.creationDate: calls[0].at.addingTimeInterval(-3600)], ofItemAtPath: file.path)
}

private struct Work {
    let daemon: Daemon, path: String, logs: URL, work: Worktree
    let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(60)
    init() throws {
        let home = tmp()
        (daemon, path) = (try Daemon(root: tmp()), try makeRepo())
        logs = home.appendingPathComponent("projects/-work-app")
        daemon.agentUsage.conversations.homes.withLock {
            $0 = (home.appendingPathComponent("projects"), home.appendingPathComponent("sessions"))
        }
        let repo = Repo(name: "app", path: path)
        work = Worktree(repoId: repo.id, branch: "main", path: path)
        try daemon.store.save(repo)
        try daemon.store.save(work)
    }
    func ago(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today }
    /// The answer, Claude Code's parts only: other agents' default folders may have chats of their own.
    func tasks() async throws -> UsageTasks.Result {
        var answer = try (try await daemon.handle("usage.tasks", .obj([:]), conn: -1)).decode(UsageTasks.Result.self)
        answer.parts = answer.parts.filter { $0.agent == Session.claudeAgent }
        return answer
    }
    func chat(_ id: String, env: [String: String]? = nil) throws -> Session {
        var session = Session(
            worktreeId: work.id, cwd: path, command: "claude", agent: Session.claudeAgent,
            argv: ["claude", "--session-id", id])
        session.env = env
        try daemon.store.save(session)
        return session
    }
}

/// A chat that worked on two branches costs each its own part, a subagent's work is its chat's, and a branch's cost
/// counts from before the listed days. Work older than those is left out.
@Test func aTasksCostIsSplitByBranch() async throws {
    let w = try Work(), logs = w.logs
    try log(
        logs.appendingPathComponent("s1.jsonl"), cwd: w.path,
        [(w.ago(20), "fix"), (w.ago(1), "fix"), (w.today, "main"), (w.today, "emails")])
    try log(logs.appendingPathComponent("s1/subagents/agent-a.jsonl"), cwd: w.path + "/Sources", [(w.today, "emails")])
    try log(logs.appendingPathComponent("s2.jsonl"), cwd: w.path, [(w.ago(20), "emails")])
    try log(logs.appendingPathComponent("old.jsonl"), cwd: w.path, [(w.ago(20), "old"), (w.ago(20), "main")])
    let session = try w.chat("s1"), parts = try await w.tasks().parts
    let name = { (days: Int) in UsageIndex.day(w.ago(days)) }
    #expect(
        parts.map { "\($0.chat) \($0.branch ?? "-") \($0.turns)" } == [
            "s1 - 1", "s1 emails 1", "s1 fix 2", "s2 emails 1"
        ])
    #expect(parts.allSatisfy { $0.project == "app" && $0.repo == w.work.repoId && $0.model == "claude-sonnet-5-5" })
    #expect(parts.map(\.session) == [session.id, session.id, session.id, nil])
    #expect(parts[1].days == [.init(day: name(0), cost: 4)])
    #expect(parts[2].days == [.init(day: name(20), cost: 2), .init(day: name(1), cost: 2)])
}

/// Claude Code logs the branch of the folder it came from for some calls after it moved to a worktree. They count for
/// the branch worked on there, also once the folder is gone; work in the project's own folder stays on no branch.
@Test func workInAWorktreesFolderIsItsBranchs() async throws {
    let w = try Work(), folder = w.path + "/.claude/worktrees/emails"
    var now = w.work
    now.branch = "aside"   // what is checked out in the project's own folder by now says nothing of older calls
    try w.daemon.store.save(now)
    try log(
        w.logs.appendingPathComponent("s1.jsonl"), cwd: folder,
        [(w.today, "main"), (w.today, "HEAD"), (w.today, "emails"), (w.today, "emails"), (w.today, "aside")])
    try log(w.logs.appendingPathComponent("s2.jsonl"), cwd: folder + "/Sources", [(w.today, "main")])
    try log(w.logs.appendingPathComponent("s3.jsonl"), cwd: w.path, [(w.today, "main"), (w.today, "emails")])
    try log(
        w.logs.appendingPathComponent("s4.jsonl"), cwd: w.path + "/.claude/worktrees/look", [(w.today, "main")])
    let parts = try await w.tasks().parts
    #expect(
        parts.map { "\($0.chat) \($0.branch ?? "-") \($0.turns)" } == [
            "s1 aside 1", "s1 emails 4", "s2 emails 1", "s3 - 1", "s3 emails 1", "s4 - 1"
        ])
}

/// A provider's key in the chat's own variables means the API; a plan's limit means the plan; with neither known it
/// says neither.
@Test func workIsPaidByTheAPIOrAPlan() async throws {
    let w = try Work()
    try log(w.logs.appendingPathComponent("key.jsonl"), cwd: w.path, [(w.today, "main")])
    try log(w.logs.appendingPathComponent("none.jsonl"), cwd: w.path, [(w.today, "main")])
    _ = try w.chat("key", env: ["ANTHROPIC_API_KEY": "sk-test"])
    _ = try w.chat("none", env: ["ANTHROPIC_API_KEY": ""])
    func paid() async throws -> [Bool?] { try await w.tasks().parts.map(\.api) }
    #expect(try await paid() == [true, nil])
    w.daemon.agentUsage.plans.withLock { $0[Session.claudeAgent] = .init(fails: 2) }
    #expect(try await paid() == [true, true])   // no plan was found: the API
    w.daemon.agentUsage.recordLimits([.init(kind: "week", percent: 30, resets: nil)])
    #expect(try await paid() == [true, false])
}

/// A key set for the agent in Kelp's settings counts for work that is no chat of Kelp's now, too.
@Test func aKeyInTheAgentsSettingsPaysForAllItsWork() async throws {
    let w = try Work()
    try log(w.logs.appendingPathComponent("gone.jsonl"), cwd: w.path, [(w.today, "main")])
    let dir = Paths.agents(in: w.daemon.agentUsage.root)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try
        #"{"id":"claude","name":"Claude Code","command":"claude","env":{"ANTHROPIC_API_KEY":"sk-test"},"providers":[{"name":"Key","env":["ANTHROPIC_API_KEY="]}]}"#
        .write(to: dir.appendingPathComponent("claude.json"), atomically: true, encoding: .utf8)
    #expect(try await w.tasks().parts.map(\.api) == [true])
}

/// A commit made in the project's main checkout is of the chat whose turn there began last before it.
@Test func aCommitIsOfTheChatThatWorkedThereLast() async throws {
    let w = try Work(), first = try w.chat("s1"), second = try w.chat("s2")
    func turn(_ session: Session, _ at: Date) throws {
        _ = try w.daemon.store.addTurn(
            .init(session: session.id, tree: "t", head: nil, folder: w.path, prompt: "", at: at))
    }
    try turn(first, Date().addingTimeInterval(-600))
    #expect(try Git.commitsMade(w.path, since: w.ago(1), remotes: .none).count == 1)
    #expect(try await w.tasks().committed.keys.sorted() == [first.id])
    try turn(second, Date().addingTimeInterval(600))
    #expect(try await w.tasks().committed.keys.sorted() == [first.id])
}

extension Work {
    /// A conversation of Codex's in the project's folder, begun that many minutes ago.
    fileprivate func rollout(_ thread: String, begun minutes: Double) throws {
        let sessions = logs.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("sessions")
        let stamp = DateFormatter(), begun = Date().addingTimeInterval(-minutes * 60)
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy/MM/dd/'rollout-'yyyy-MM-dd'T'HH-mm-ss"
        let file = sessions.appendingPathComponent("\(stamp.string(from: begun))-\(thread).jsonl")
        let at = ISO8601DateFormatter().string(from: begun)
        let lines = [
            #"{"timestamp":"\#(at)","type":"session_meta","payload":{"id":"\#(thread)","timestamp":"\#(at)","cwd":"\#(path)","git":{"branch":"docs"}}}"#,
            #"{"timestamp":"\#(at)","type":"turn_context","payload":{"cwd":"\#(path)","model":"gpt-5.5"}}"#,
            #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":100,"output_tokens":20},"total_token_usage":{"total_tokens":120}}}}"#
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.creationDate: begun.addingTimeInterval(-30)], ofItemAtPath: file.path)
    }
}

/// A Codex chat has the cost of the conversation its command names. One that names none yet has the first begun in its
/// folder after it was opened that no other chat has, and one where nothing was said has none.
@Test(
    arguments: [
        ([(90, nil, "Docs"), (5, nil, "Docs")], [89, 4], [0, 1]),   // not the folder's newest
        ([(60, nil, "Docs"), (50, nil, "Docs")], [40, 30], [1, 0]),   // the newer one was asked first
        ([(60, nil, "Docs"), (10, 0, "Docs")], [90, 5], [1, 0]),   // opened again, the newer went on with its own
        ([(60, nil, "Docs"), (8, nil, "")], [5], [0])
    ] as [(chats: [(opened: Double, resumes: Int?, title: String)], begun: [Double], whose: [Int])])
func eachCodexChatHasItsOwnRollout(
    chats: [(opened: Double, resumes: Int?, title: String)], begun: [Double], whose: [Int]
) async throws {
    let w = try Work(), threads = begun.indices.map { "019a0000-0000-7000-8000-00000000000\($0)" }
    for (thread, begun) in zip(threads, begun) { try w.rollout(thread, begun: begun) }
    let sessions = chats.map { chat in
        Session(
            worktreeId: w.work.id, cwd: w.path, command: "codex", agent: Session.codexAgent,
            createdAt: Date().addingTimeInterval(-chat.opened * 60), title: chat.title,
            argv: ["codex"] + (chat.resumes.map { ["resume", threads[$0]] } ?? []))
    }
    for session in sessions { try w.daemon.store.save(session) }
    let answer = try (try await w.daemon.handle("usage.tasks", .obj([:]), conn: -1)).decode(UsageTasks.Result.self)
    let parts = answer.parts.filter { $0.agent == Session.codexAgent }
    #expect(parts.map(\.chat) == threads)
    #expect(parts.map(\.session) == whose.map { sessions[$0].id })
    #expect(parts.allSatisfy { $0.branch == "docs" && $0.turns == 1 })
}

/// The other agents' costs too are of the chat whose command names the conversation, as each one's log or database
/// calls it.
@Test(
    arguments: [
        (["grok", "--session-id", "g1"], "/h/.grok/sessions/%2Fp/g1/updates.jsonl", nil),
        (["omp", "--resume", "/h/.omp/sessions/-p/o1.jsonl"], "/h/.omp/sessions/-p/o1.jsonl", nil),
        (["qwen", "--resume", "q1"], "/h/.qwen/projects/-p/chats/q1.jsonl", nil),
        (["copilot", "--resume", "c1"], "", "c1"), (["opencode", "--session", "ses_1"], "", "ses_1"),
        (["kilo", "--session", "ses_2"], "", "ses_2")
    ] as [([String], String, String?)])
func eachAgentsCostIsOfTheChatThatNamesIt(argv: [String], file: String, conversation: String?) throws {
    let d = try Daemon(root: tmp()), agent = argv[0]
    let session = Session(cwd: "/no such/p", command: agent, agent: agent, title: "Docs", argv: argv)
    try d.store.save(session)
    let row = UsageIndex.Row(
        day: UsageIndex.day(Date()), model: "m", cwd: "/no such/p", tally: .init(), file: file,
        chat: conversation.map { .init(id: $0, title: nil) })
    #expect(UsageTasks.chats([session], [(agent, row)], .of(d)) == [UsageTasks.chat((agent, row)): session.id])
}

/// Grok and Kimi call every log the same: its folder tells the conversation, and a subagent's is its chat's.
@Test(arguments: [
    ("claude", "/h/.claude/projects/-p/s1.jsonl", "s1"),
    ("claude", "/h/.claude/projects/-p/s1/subagents/agent-a.jsonl", "s1"),
    ("grok", "/h/.grok/sessions/%2Fp/g1/updates.jsonl", "g1"),
    ("kimi", "/h/.kimi-code/sessions/p/session_k1/agents/main/wire.jsonl", "session_k1"),
    ("kimi", "/h/.kimi-code/sessions/p/session_k1/agents/look/wire.jsonl", "session_k1"),
    ("antigravity", "", "antigravity:/p")
])
func aCallIsOfItsLogsConversation(agent: String, file: String, conversation: String) {
    let row = UsageIndex.Row(day: "2026-12-29", model: "m", cwd: "/p", tally: .init(), file: file)
    #expect(UsageTasks.chat((agent, row)) == conversation)
}
