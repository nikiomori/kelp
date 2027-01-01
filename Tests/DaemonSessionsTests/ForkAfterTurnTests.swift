import AgentData
import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A program standing in for an agent: `answer` is what it runs when asked for a copy, and in a terminal it waits.
private func standIn(_ id: String, _ answer: String, in dir: URL) throws -> AgentManifest {
    let file = dir.appendingPathComponent(id)
    try ("#!/bin/sh\n" + answer + "\nexec sleep 30\n").write(to: file, atomically: true, encoding: .utf8)
    chmod(file.path, 0o755)
    var agent = AgentManifest(id: id, name: id, command: file.path)
    agent.transcript = id == "codex" ? .codex : .claude
    if id == "claude" { (agent.sessionIdFlag, agent.resumeIdFlag) = ("--session-id", "--resume") }
    return agent
}

private let copy = "11111111-2222-4333-8444-555555555555"

/// A fork after an earlier turn opens a copy Claude Code cut there, and the chat keeps its own conversation. A turn
/// that isn't in the chat is refused before any program runs, and a copy that fails says why.
@Test func aClaudeForkGoesOnFromAnEarlierTurn() async throws {
    let dir = tmp(), asked = dir.appendingPathComponent("asked"), broken = dir.appendingPathComponent("broken")
    let claude = try standIn(
        "claude",
        #"""
        if [ "$1" = "-p" ]; then
          printf '%s\n' "$@" > '\#(asked.path)'
          [ -f '\#(broken.path)' ] && { echo "no such message" >&2; exit 1; }
          echo '{"session_id":"\#(copy)"}'; exit 0
        fi
        """#, in: dir)
    let (d, c, _) = try daemon(agents: [claude])
    defer { d.stop() }
    let projects = dir.appendingPathComponent("projects"), cwd = tmp().path
    d.agentUsage.conversations.homes.withLock { $0 = (projects, dir.appendingPathComponent("sessions")) }
    let chat = try await c.call(SessionCreate(cwd: cwd, agent: "claude"))
    #expect(try await c.call(SessionForkPoints(id: chat.id)).isEmpty, "nothing said yet")

    let folder = ClaudeHistory.folder(cwd: cwd, root: projects)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let id = try #require(chat.argv.last { UUID(uuidString: $0) != nil })
    try #"""
    {"type":"user","uuid":"u1","message":{"content":"Add a retry"}}
    {"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"content":[{"type":"text","text":"Added."}]}}
    {"type":"user","uuid":"u2","parentUuid":"a1","message":{"content":"Move the timer"}}
    {"type":"assistant","uuid":"a2","parentUuid":"u2","message":{"content":[{"type":"text","text":"Moved."}]}}

    """#.write(to: folder.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
    #expect(try await c.call(SessionForkPoints(id: chat.id)).map(\.prompt) == ["Add a retry"])

    await #expect(throws: (any Error).self) { try await c.call(SessionFork(id: chat.id, after: "a9")) }
    #expect(!FileManager.default.fileExists(atPath: asked.path))

    let fork = try await c.call(SessionFork(id: chat.id, after: "a1"))
    let words = try String(contentsOf: asked, encoding: .utf8).split(separator: "\n").map(String.init)
    func value(_ flag: String, in argv: [String]) -> String? {
        argv.firstIndex(of: flag).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
    }
    #expect(value("--resume", in: words) == id && value("--resume-session-at", in: words) == "a1")
    #expect(words.contains("--fork-session"), "a copy: the chat's own conversation isn't cut")
    #expect(value("--resume", in: fork.argv) == copy && fork.argv.contains("--fork-session"))
    #expect(fork.title.hasSuffix("(fork)") && fork.worktreeId == chat.worktreeId && fork.cwd == chat.cwd)
    #expect(try await c.call(SessionList()).first { $0.id == chat.id }?.argv == chat.argv)

    try Data().write(to: broken)
    let count = try await c.call(SessionList()).count
    do {
        _ = try await c.call(SessionFork(id: chat.id, after: "a1"))
        Issue.record("the copy failed, so there is nothing to open")
    } catch { #expect("\(error)".contains("no such message")) }
    #expect(try await c.call(SessionList()).count == count)
    for session in [chat, fork] { _ = try await c.call(SessionKill(id: session.id)) }
}

/// A chat of Codex's in its folder `sessions`, as if begun in `cwd` just now. Its turns are "t1" and on.
func writeCodexChat(_ thread: String, _ prompts: [String], cwd: String, in sessions: URL) throws {
    let now = Date(), at = now.addingTimeInterval(1).ISO8601Format(), stamp = DateFormatter()
    stamp.locale = Locale(identifier: "en_US_POSIX")
    stamp.dateFormat = "yyyy/MM/dd"
    let folder = sessions.appendingPathComponent(stamp.string(from: now))
    stamp.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let head =
        #"{"timestamp":"\#(at)","type":"session_meta","payload":{"id":"\#(thread)","cwd":"\#(cwd)","timestamp":"\#(at)"}}"#
    let turns = prompts.enumerated().map { index, prompt in
        #"""
        {"timestamp":"\#(at)","type":"event_msg","payload":{"type":"task_started","turn_id":"t\#(index + 1)"}}
        {"timestamp":"\#(at)","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"\#(prompt)"}]}}
        {"timestamp":"\#(at)","type":"event_msg","payload":{"type":"task_complete","turn_id":"t\#(index + 1)"}}

        """#
    }
    try (head + "\n" + turns.joined()).write(
        to: folder.appendingPathComponent("rollout-\(stamp.string(from: now))-\(thread).jsonl"), atomically: true,
        encoding: .utf8)
}

/// Codex cuts the copy itself (`thread/fork`), and the fork opens that thread. What it was writing as it was stopped
/// isn't in there: the chat's row has that.
@Test func aCodexForkGoesOnFromAnEarlierTurn() async throws {
    let dir = tmp(), asked = dir.appendingPathComponent("asked")
    let codex = try standIn(
        "codex",
        #"""
        if [ "$1" = "app-server" ]; then
          while read -r line; do case "$line" in *thread/fork*)
            printf '%s\n' "$line" > '\#(asked.path)'
            echo '{"id":2,"result":{"thread":{"id":"\#(copy)"}}}';; esac; done
          exit 0
        fi
        """#, in: dir)
    let (d, c, _) = try daemon(agents: [codex])
    defer { d.stop() }
    let sessions = dir.appendingPathComponent("sessions"), cwd = try #require(Paths.real(tmp().path))
    d.agentUsage.conversations.homes.withLock { $0 = (dir.appendingPathComponent("projects"), sessions) }
    let chat = try await c.call(SessionCreate(cwd: cwd, agent: "codex", title: "Retries"))
    let thread = "01a29a98-da43-7d30-95df-0a108970ab59"
    try writeCodexChat(thread, ["Add a retry", "Move the timer"], cwd: cwd, in: sessions)
    let now = Date()
    #expect(try await c.call(SessionForkPoints(id: chat.id)).map(\.id) == ["t1"])
    try d.store.keep([.init(began: now, at: now, text: "I read the")], for: chat.id)
    let fork = try await c.call(SessionFork(id: chat.id, after: "t1"))
    #expect(try d.store.stoppedWords(of: fork.id).map(\.text) == ["I read the"])
    let line = try String(contentsOf: asked, encoding: .utf8)
    #expect(line.contains(thread) && line.contains(#""lastTurnId":"t1""#))
    #expect(fork.argv.suffix(2) == ["resume", copy])
    for session in [chat, fork] { _ = try await c.call(SessionKill(id: session.id)) }
}

/// A chat's first message asked another way starts a chat with its settings and none of its conversation, however the
/// chat's own command names that.
@Test(arguments: [
    (["--effort", "high", "--session-id", "x"], ["--effort", "high"]),
    (["--effort", "high", "--resume", "x", "--fork-session"], ["--effort", "high"]),
    (["--continue", "--effort", "high"], ["--effort", "high"])
])
func aClaudeCommandNamesNoConversationAfresh(argv: [String], fresh: [String]) throws {
    let claude = try #require(AgentManifest.presets.first { $0.id == "claude" })
    #expect(claude.afresh(argv) == fresh)
}

@Test func aForkFromTheStartIsANewChatThatIsAskedThePrompt() async throws {
    let dir = tmp(), typed = dir.appendingPathComponent("typed")
    let claude = try standIn("claude", "echo ready; cat > '\(typed.path)'", in: dir)
    let (d, c, _) = try daemon(agents: [claude])
    defer { d.stop() }
    let chat = try await c.call(SessionCreate(cwd: tmp().path, agent: "claude", title: "Uploads"))
    try d.store.keep([.init(began: Date(), at: Date(), text: "I read the")], for: chat.id)
    let fork = try await c.call(SessionFork(id: chat.id, fromStart: true, prompt: "Look, don't change"))
    let ids = [chat, fork].map { $0.argv.last }
    #expect(fork.argv.dropLast() == chat.argv.dropLast() && ids[0] != ids[1], "its own conversation")
    #expect(try fork.title != "Uploads (fork)" && d.store.stoppedWords(of: fork.id).isEmpty)
    #expect(
        try await waitFor(30) {
            FileManager.default.contents(atPath: typed.path).map { String(decoding: $0, as: UTF8.self) }?
                .contains("Look, don't change") == true
        })
    for session in [chat, fork] { _ = try await c.call(SessionKill(id: session.id)) }
}
