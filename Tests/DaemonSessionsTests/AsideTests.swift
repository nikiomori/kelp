import AgentData
import Agents
import Core
import CoreEvents
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// Questions asked beside a chat's work (`session.aside`): a copy of its conversation answers.

private let copy = "11111111-2222-4333-8444-555555555555"

/// Claude Code's stand-in: in a terminal it waits. Asked with `-p`, it notes how and says two pieces of an answer, or
/// fails with `broken`, or with `slow` says nothing until it is stopped.
private struct Fixture {
    let dir = tmp(), cwd = tmp().path, d: Daemon, c: RPCClient, chat: Session

    init() async throws {
        let file = dir.appendingPathComponent("claude")
        try #"""
        #!/bin/sh
        cd '\#(dir.path)'
        if [ "$1" = "-p" ]; then
          printf '%s\n' "$@" > asked
          [ -f broken ] && { echo '404: {"error":{"message":"no such model"}}' >&2; exit 1; }
          [ -f slow ] && { touch began; exec sleep 60; }
          echo '{"type":"system","subtype":"init","session_id":"\#(copy)"}'
          echo '{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text","text":""}}}'
          echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"To spread "}}}'
          sleep 0.3
          echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"them out."}}}'
          echo '{"type":"result","is_error":false,"result":"To spread them out."}'
          exit 0
        fi
        printf 'ready\n> '
        exec cat > typed
        """#.write(to: file, atomically: true, encoding: .utf8)
        chmod(file.path, 0o755)
        var claude = AgentManifest(id: "claude", name: "Claude Code", command: file.path)
        (claude.transcript, claude.sessionIdFlag, claude.resumeIdFlag) = (.claude, "--session-id", "--resume")
        (d, c, _) = try daemon(agents: [claude])
        let projects = dir.appendingPathComponent("projects"), sessions = dir.appendingPathComponent("sessions")
        d.agentUsage.conversations.homes.withLock { $0 = (projects, sessions) }
        chat = try await c.call(SessionCreate(cwd: cwd, agent: "claude", title: "Uploads"))
        let folder = ClaudeHistory.folder(cwd: cwd, root: projects)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"type":"user","uuid":"u0","message":{"content":"Add a retry"}}"#
            .write(to: folder.appendingPathComponent(conversation + ".jsonl"), atomically: true, encoding: .utf8)
        let id = chat.id, live = d.sessions
        #expect(try await waitFor(30) { live.existing(id)?.startedUp == true })
    }
    var conversation: String { chat.argv.last { UUID(uuidString: $0) != nil } ?? "" }
    func put(_ name: String) throws { try Data().write(to: dir.appendingPathComponent(name)) }
    var asked: [String] {
        ((try? String(contentsOf: dir.appendingPathComponent("asked"), encoding: .utf8)) ?? "")
            .components(separatedBy: "\n")
    }
}

/// The words come while they are said, the chat hears nothing, and the copy can be asked more and opened as a chat.
@Test func aQuestionIsAnsweredAside() async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    let heard = OSAllocatedUnfairLock<[String]>(initialState: [])
    f.c.onEvent = { if let said = $0 as? AsideEvent, said.ask == "1" { heard.withLock { $0.append(said.text) } } }
    let answer = try await f.c.call(SessionAside(id: f.chat.id, ask: "1", question: "Why?", quote: "twice\nas long"))
    #expect(answer == .init(text: "To spread them out.", conversation: copy))
    #expect(heard.withLock(\.self).first == "To spread ")
    #expect(f.asked.first == "-p" && f.asked[1].hasPrefix("<kelp-aside>"))
    #expect(f.asked[2..<9] == ["", "> twice", "> as long", "", "Why?", "--resume", f.conversation])
    #expect(f.asked.contains("--fork-session"))
    #expect(f.asked.contains(#"{"disableAllHooks":true,"permissions":{"ask":["*"]}}"#))   // no tool runs
    #expect(try Data(contentsOf: f.dir.appendingPathComponent("typed")).isEmpty)

    _ = try await f.c.call(SessionAside(id: f.chat.id, ask: "2", question: "And then?", conversation: copy))
    #expect(f.asked[2..<6] == ["", "And then?", "--resume", copy] && !f.asked.contains("--fork-session"))
    let chat = try await f.c.call(SessionFork(id: f.chat.id, earlier: copy))
    #expect(chat.argv.suffix(3) == ["--resume", copy, "--fork-session"])
    for id in [f.chat.id, chat.id] { _ = try await f.c.call(SessionKill(id: id)) }
}

@Test func aQuestionAsideFailsWithTheReasonAndStops() async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    // Only a conversation that answered here can be asked more.
    await #expect(throws: RPCError.self) {
        try await f.c.call(SessionAside(id: f.chat.id, ask: "0", question: "Why?", conversation: copy))
    }
    #expect(f.asked == [""])
    try f.put("slow")
    let asking = Task { try await f.c.call(SessionAside(id: f.chat.id, ask: "1", question: "Why?")) }
    let began = f.dir.appendingPathComponent("began").path
    #expect(try await waitFor(20) { FileManager.default.fileExists(atPath: began) })
    _ = try await f.c.call(SessionAsideStop(ask: "1"))
    await #expect(throws: RPCError.self) { try await asking.value }
    try f.put("broken")
    do {
        _ = try await f.c.call(SessionAside(id: f.chat.id, ask: "2", question: "Why?"))
        Issue.record("it answered")
    } catch let error as RPCError { #expect(error.message.hasSuffix("didn't answer. 404: no such model")) }
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

@Test(
    arguments: [
        // Claude Code: cut in the middle of a line, with a tool refused between two messages
        (
            [
                #"{"type":"system","session_id":"c"}"# + "\n" + #"{"type":"stream_event","event":{"type":"content_blo"#,
                #"ck_start","content_block":{"type":"text"}}}"# + "\n",
                #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"text":"One."}}}"# + "\n",
                #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"partial_json":"{"}}}"# + "\n",
                #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text"}}}"#
                    + "\n",
                #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"text":"Two."}}}"# + "\n"
            ], "One.\n\nTwo.", "c", nil
        ),
        ([#"{"type":"result","is_error":true,"result":"Not logged in"}"# + "\n"], "", nil, "Not logged in"),
        // Codex
        (
            [
                #"{"type":"thread.started","thread_id":"t"}"# + "\n",
                #"{"type":"item.completed","item":{"type":"command_execution","text":"x"}}"# + "\n",
                #"{"type":"item.completed","item":{"type":"agent_message","text":"One."}}"# + "\n"
            ], "One.", "t", nil
        ),
        ([#"{"type":"turn.failed","error":{"message":"No credits"}}"# + "\n"], "", nil, "No credits")
    ] as [([String], String, String?, String?)])
func whatIsSaidAsideIsRead(output: [String], text: String, conversation: String?, failure: String?) {
    var words = AsideWords()
    for piece in output { _ = words.hear(Data(piece.utf8)) }
    #expect(words.text == text && words.conversation == conversation && words.failure == failure)
}

/// The other agents' answers, line by line: two messages with a step between them, and a request that failed.
@Test(
    arguments: [
        (   // Pi and oh-my-pi, which try again by themselves
            [
                #"{"type":"message_end","message":{"role":"user"}}"#,
                #"{"type":"message_end","message":{"role":"assistant","stopReason":"error","errorMessage":"429"}}"#,
                #"{"type":"message_update","assistantMessageEvent":{"type":"text_start"}}"#,
                #"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"On"}}"#,
                #"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"e."}}"#,
                #"{"type":"message_update","assistantMessageEvent":{"type":"toolcall_delta","delta":"{}"}}"#,
                #"{"type":"message_end","message":{"role":"assistant","stopReason":"toolUse"}}"#,
                #"{"type":"message_update","assistantMessageEvent":{"type":"text_start"}}"#,
                #"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"Two."}}"#,
                #"{"type":"message_end","message":{"role":"assistant","stopReason":"stop"}}"#
            ], nil
        ),
        (
            [
                #"{"type":"message_end","message":{"role":"assistant","stopReason":"error","errorMessage":"No money"}}"#
            ],
            "No money"
        ),
        (   // OpenCode and Kilo
            [
                #"{"type":"text","sessionID":"s","part":{"type":"text","text":"One."}}"#,
                #"{"type":"tool_use","sessionID":"s","part":{"type":"tool","tool":"read"}}"#,
                #"{"type":"text","sessionID":"s","part":{"type":"text","text":"Two."}}"#
            ], nil
        ),
        ([#"{"type":"error","error":{"type":"provider.quota","message":"No money"}}"#], "No money"),
        ([#"{"type":"error","error":{"name":"APIError","data":{"message":"No money"}}}"#], "No money"),
        (   // Copilot
            [
                #"{"type":"assistant.message_start","data":{"messageId":"1"}}"#,
                #"{"type":"assistant.message_delta","data":{"deltaContent":"One."}}"#,
                #"{"type":"assistant.message","data":{"content":"One."}}"#,
                #"{"type":"tool.execution_start","data":{"toolName":"view"}}"#,
                #"{"type":"assistant.message_start","data":{"messageId":"2"}}"#,
                #"{"type":"assistant.message_delta","data":{"deltaContent":"Two."}}"#,
                #"{"type":"result","exitCode":0}"#
            ], nil
        ),
        ([#"{"type":"session.error","data":{"message":"No money"}}"#], "No money"),
        (   // Grok, which gives no sign of a new message but the steps before it
            [
                #"{"type":"tool_call"}"#, #"{"type":"text","data":"On"}"#, #"{"type":"text","data":"e."}"#,
                #"{"type":"usage"}"#, #"{"type":"tool_call"}"#, #"{"type":"tool_call"}"#,
                #"{"type":"text","data":"Two."}"#, #"{"type":"end","stopReason":"end_turn"}"#
            ], nil
        ),
        ([#"{"type":"error","message":"No money"}"#], "No money"),
        // Qwen Code answers as Claude Code does, and fails in its own way
        ([#"{"type":"result","is_error":true,"error":{"message":"No money"}}"#], "No money")
    ] as [([String], String?)])
func whatAnotherAgentSaysAsideIsRead(lines: [String], failure: String?) {
    var words = AsideWords()
    for line in lines { _ = words.hear(Data((line + "\n").utf8)) }
    #expect(words.text == (failure == nil ? "One.\n\nTwo." : "") && words.failure == failure)
}

/// How to answer stands before the question, so no agent reads one that begins with a dash as an option.
@Test(arguments: [nil, "- both"]) func aQuestionIsNoOption(quote: String?) {
    #expect(Asides.prompt(.init(id: "s", ask: "1", question: "-1 or 0?", quote: quote)).hasPrefix("<kelp-aside>"))
}

/// Grok, Qwen Code, oh-my-pi and Claude Code read a file that a prompt names with an @ before they ask their model.
/// The name no longer reads as one, and an answer that repeats it can be copied.
@Test func aFileNamedAsideIsntRead() {
    let prompt = Asides.prompt(.init(id: "s", ask: "1", question: "Is @a.txt one?", quote: "It is in @.env"))
    #expect(!prompt.contains("@.env") && !prompt.contains("@a.txt"))
    var words = AsideWords()
    _ = words.hear(Data((#"{"type":"text","data":"No, @\u2060.env is."}"# + "\n").utf8))
    #expect(words.text == "No, @.env is.")
}

/// Nobody could answer when a tool has to ask, and what the person allowed for good would run: each program is told in
/// its own words to offer none. What they do then was tried with the programs themselves.
@Test(
    arguments: [
        ("claude", ["--permission-prompts", "none", "--permission-mode", "dontAsk"]),   // offered, and each call refused
        ("codex", ["--sandbox", "read-only"]), ("codex", ["--disable", "shell_tool"]),
        ("codex", ["--disable", "plugins"]),
        ("codex", ["-c", "agents.enabled=false"]),
        ("codex", ["-c", #"mcp_servers={"plums"={enabled=false},"plu.ms"={enabled=false}}"#]),
        ("opencode", ["--agent", "kelp-aside"]), ("kilo", ["--agent", "kelp-aside"]),
        ("pi", ["--no-tools"]), ("omp", ["--no-tools"]), ("copilot", ["--available-tools", "none"]),
        ("grok", ["--tools", "todo_write", "--disallowed-tools", "todo_write,search_tool,use_tool"]),
        ("qwen", ["--core-tools", "none", "--max-tool-calls", "0", "--exclude-tools"])
    ] as [(String, [String])])
func noToolIsOfferedAside(agent: String, told: [String]) throws {
    let preset = try #require(AgentManifest.presets.first { $0.id == agent })
    let command =
        switch agent {
        case "claude": Asides.arguments(agent, codex: nil, "copy", "Why?", more: false)
        case "codex": Asides.arguments(agent, codex: ["plums", "plu.ms"], "copy", "Why?", more: false)
        default: try AgentCopy(agent: preset, cwd: "/", env: [:]).asking(agent, "copy", "Why?", [agent])
        }
    #expect(command.contains(told))
    let named = Set(command.flatMap { $0.components(separatedBy: ",") })
    #expect(named.isDisjoint(with: ["read", "read_file", "view", "grep", "grep_search", "glob", "ls", "list_dir"]))
    guard let given = command.first(where: { $0.contains("_CONFIG_CONTENT=") })?.split(separator: "=", maxSplits: 1)
    else { return }
    let settings = try JSONDecoder().decode(JSONValue.self, from: Data(given[1].utf8))
    #expect(settings["agent"]?["kelp-aside"]?["permission"] == .object(["*": "deny"]))
}

/// Codex says itself which servers it would offer tools of, in the chat's folder, as a project can have its own. When
/// it doesn't, it isn't asked.
@Test func codexAnswersAsideWithoutItsServers() async throws {
    let dir = tmp(), cwd = try #require(Paths.real(tmp().path)), asked = dir.appendingPathComponent("asked")
    let file = dir.appendingPathComponent("codex"), broken = dir.appendingPathComponent("broken")
    try #"""
    #!/bin/sh
    case "$*" in
    *"mcp list --json")
      [ -f '\#(broken.path)' ] && { echo 'bad settings' >&2; exit 1; }
      echo "[{\"name\":\"plums\",\"enabled\":true},{\"name\":\"$(basename "$PWD")\"}]"; exit 0;;
    exec*)
      printf '%s\n' "$@" > '\#(asked.path)'
      echo '{"type":"thread.started","thread_id":"\#(copy)"}'
      echo '{"type":"item.completed","item":{"type":"agent_message","text":"To spread them out."}}'; exit 0;;
    esac
    printf 'ready\n> '
    exec cat
    """#.write(to: file, atomically: true, encoding: .utf8)
    chmod(file.path, 0o755)
    var codex = AgentManifest(id: "codex", name: "Codex", command: file.path)
    codex.transcript = .codex
    let (d, c, _) = try daemon(agents: [codex]), sessions = dir.appendingPathComponent("sessions")
    defer { d.stop() }
    d.agentUsage.conversations.homes.withLock { $0 = (dir.appendingPathComponent("projects"), sessions) }
    let chat = try await c.call(SessionCreate(cwd: cwd, agent: "codex", title: "Retries"))
    let thread = UUID().uuidString.lowercased()
    try writeCodexChat(thread, ["Add a retry"], cwd: cwd, in: sessions)
    let answer = try await c.call(SessionAside(id: chat.id, ask: "1", question: "Why?"))
    #expect(answer == .init(text: "To spread them out.", conversation: copy))
    let words = try String(contentsOf: asked, encoding: .utf8).components(separatedBy: "\n"),
        folder = URL(filePath: cwd)
    #expect(words.contains(#"mcp_servers={"plums"={enabled=false},"\#(folder.lastPathComponent)"={enabled=false}}"#))
    #expect(words.contains(["fork", thread]))

    try FileManager.default.removeItem(at: asked)
    try Data().write(to: broken)
    let error = await #expect(throws: RPCError.self) {
        try await c.call(SessionAside(id: chat.id, ask: "2", question: "Why?"))
    }
    #expect(error?.message == "Codex didn't answer. bad settings")
    #expect(!FileManager.default.fileExists(atPath: asked.path))
    _ = try await c.call(SessionKill(id: chat.id))
}
