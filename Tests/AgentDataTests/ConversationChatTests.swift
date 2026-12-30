import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData

private func data(_ lines: [[String: Any]]) throws -> Data {
    var out = Data()
    for line in lines { out += try JSONSerialization.data(withJSONObject: line) + Data("\n".utf8) }
    return out
}
private func at(_ second: Int) -> String { String(format: "2026-12-22T10:00:%02d.000Z", second) }
private func said(_ role: String, _ content: Any, _ second: Int, _ more: [String: Any] = [:]) -> [String: Any] {
    ["type": role, "timestamp": at(second), "message": ["content": content]].merging(more) { $1 }
}
private func tool(_ id: String, _ name: String, _ input: [String: Any], _ second: Int) -> [String: Any] {
    said("assistant", [["type": "tool_use", "id": id, "name": name, "input": input]], second)
}
private func result(_ id: String, _ second: Int, failed: Bool = false, _ detail: [String: Any] = [:]) -> [String: Any] {
    said(
        "user", [["type": "tool_result", "tool_use_id": id, "is_error": failed, "content": "…"]], second,
        ["toolUseResult": detail])
}
private func patch(_ lines: [String]) -> [String: Any] { ["structuredPatch": [["lines": lines]]] }

private var claude: [[String: Any]] {
    [
        said("user", "Add a version command.", 1),
        tool("g", "Grep", ["pattern": "--version"], 2), result("g", 3),
        tool("e1", "Edit", ["file_path": "/p/kelp.swift"], 4), result("e1", 5, patch(["+a", " b", "-c"])),
        tool("e2", "Edit", ["file_path": "/p/kelp.swift"], 6), result("e2", 7, patch(["+d"])),
        tool("w", "Write", ["file_path": "/p/no.swift"], 8), result("w", 9, failed: true),
        said("assistant", [["type": "text", "text": "Added."]], 10)
    ]
}

/// A run of tools opens into its calls and the files they changed; a call that failed changed nothing.
@Test func aRunOfToolsKeepsItsStepsAndFiles() throws {
    let chat = ConversationTurns.chat(inTail: try data(claude), cut: false)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent])
    #expect(chat.known && !chat.more)
    let did = chat.turns[1]
    #expect(did.steps?.map(\.tool) == ["Grep", "Edit", "Edit", "Write"])
    #expect(did.steps?.map(\.detail) == ["--version", "/p/kelp.swift", "/p/kelp.swift", "/p/no.swift"])
    #expect(did.steps?.map(\.failed) == [nil, nil, nil, true])
    #expect(did.files == [.init(path: "/p/kelp.swift", added: 2, removed: 1)])
    #expect(chat.turns[0].at == JSONL.date(at(1)))
    // The phone's turns have the same steps, only where they are asked for.
    let phone = ConversationTurns.last(inTail: try data(claude), steps: true)
    #expect(phone.map(\.steps) == [nil, did.steps, nil] && phone.map(\.deeds) == [nil, did.deeds, nil])
    #expect(ConversationTurns.last(inTail: try data(claude)).allSatisfy { $0.steps == nil && $0.deeds == nil })
}

/// Codex's patch names several files, each with its own lines. A model without the tool for it sends it to the shell.
@Test(arguments: ["apply_patch", "exec_command", "shell"]) func aCodexPatchCountsEachFilesLines(tool: String) throws {
    let patch = "*** Begin Patch\n*** Update File: a.swift\n@@\n+x\n-y\n*** Add File: b.swift\n+1\n+2\n*** End Patch"
    let sent: [String: Any] =
        switch tool {
        case "shell": ["command": ["apply_patch", patch]]
        case "exec_command": ["cmd": "apply_patch <<'EOF'\n\(patch)\nEOF"]
        default: ["input": patch]
        }
    let args = String(decoding: try JSONSerialization.data(withJSONObject: sent), as: UTF8.self)
    let chat = ConversationTurns.chat(
        inTail: try data([
            [
                "type": "response_item", "timestamp": at(1),
                "payload": ["type": "function_call", "name": tool, "call_id": "c", "arguments": args]
            ],
            [
                "type": "response_item", "timestamp": at(2),
                "payload": ["type": "function_call_output", "call_id": "c", "output": "Done"]
            ]
        ]), cut: false)
    #expect(chat.turns.first?.steps == [.init(tool: "apply_patch", detail: "a.swift, b.swift", id: "c")])
    #expect(chat.turns.first?.text == "Edited a.swift, b.swift")
    #expect(
        chat.turns.first?.files
            == [.init(path: "a.swift", added: 1, removed: 1), .init(path: "b.swift", added: 2, removed: 0)])
}

/// A patch in the shell is an edit only alone. What else its command does would be told nowhere: it stays a command.
@Test(arguments: [
    ("apply_patch <<'EOF'\nPATCH\nEOF", true), ("apply_patch <<EOF\nPATCH\nEOF\n", true),
    ("apply_patch <<'EOF' && rm -r build\nPATCH\nEOF", false), ("apply_patch <<'EOF'; rm -r build\nPATCH\nEOF", false),
    ("apply_patch <<'EOF' | tee log\nPATCH\nEOF", false), ("apply_patch <<'EOF'\nPATCH\nEOF\nrm -r build", false),
    ("apply_patch <<'EOF'\nPATCH\nEOF\nrm -r build\napply_patch <<'EOF'\nPATCH\nEOF", false),
    ("cd src && apply_patch <<'EOF'\nPATCH\nEOF", false)
]) func aPatchInTheShellIsAnEditAlone(sent: String, isEdit: Bool) {
    let patch = "*** Begin Patch\n*** Update File: a.swift\n@@\n-y\n+x\n*** End Patch"
    let command = sent.replacingOccurrences(of: "PATCH", with: patch), found = isEdit ? patch : nil
    #expect(WorkLog.patch(inShell: ["cmd": command]) == found)
    #expect(WorkLog.patch(inShell: ["command": ["bash", "-lc", command]]) == found)
    #expect(WorkLog.patch(inShell: ["command": ["apply_patch", patch]]) == patch)
    #expect(WorkLog.patch(inShell: ["command": ["apply_patch", patch + "\nrm -r build"]]) == nil)
}

/// Codex writes the plan it proposes between tags of its own, which aren't words of the plan.
@Test func aCodexPlanIsReadWithoutItsTags() throws {
    let said = "Here it is.\n<proposed_plan>\n# Free each slot once\n\n1. Count a dropped upload once\n</proposed_plan>"
    let message: [String: Any] = [
        "type": "message", "role": "assistant", "content": [["type": "output_text", "text": said]]
    ]
    let chat = ConversationTurns.chat(
        inTail: try data([["type": "response_item", "timestamp": at(1), "payload": message]]), cut: false)
    #expect(chat.turns.map(\.text) == ["Here it is.\n\n# Free each slot once\n\n1. Count a dropped upload once"])
}

/// Codex tells and asks the user something with a call and works on. The words are its own, and the call no step.
@Test func whatCodexSaysAmidItsWorkIsAMessage() throws {
    func line(_ type: String, _ payload: [String: Any], _ second: Int) -> [String: Any] {
        ["type": type, "timestamp": at(second), "payload": payload]
    }
    func call(_ id: String, _ name: String, _ second: Int) -> [String: Any] {
        line("response_item", ["type": "function_call", "call_id": id, "name": name, "arguments": "{}"], second)
    }
    func item(_ id: String, _ text: String, _ second: Int, _ more: [String: Any]) -> [String: Any] {
        let item: [String: Any] = ["type": "AgentMessage", "id": id, "content": [["type": "Text", "text": text]]]
        return line("event_msg", ["type": "item_completed", "item": item.merging(more) { $1 }], second)
    }
    let first: [String: Any] = [
        "type": "message", "role": "assistant", "content": [["type": "output_text", "text": "I look."]]
    ]
    let lines = try data([
        item("m", "I look.", 1, [:]), line("response_item", first, 1),
        call("a", "send_message_to_user_async", 2), item("a", "It is line 14.", 2, ["delivery": "async"]),
        call("b", "exec_command", 3), call("c", "request_user_input_async", 4),
        item("c", "How many tries?\n- Three\n- Five", 4, ["delivery": "async"])
    ])
    let chat = ConversationTurns.chat(inTail: lines, cut: false)
    #expect(
        chat.turns.map(\.text) == ["I look.\n\nIt is line 14.", "Ran 1 command", "How many tries?\n- Three\n- Five"])
    #expect(chat.turns.flatMap { $0.steps ?? [] }.map(\.id) == ["b"])
    var log = WorkLog()   // which the work map shows
    log.read(lines)
    #expect(log.calls.map(\.id) == ["b"])
}

/// Codex's code mode runs its tools from a script, which holds the command, or the patch with its lines.
@Test func aCodexScriptReadsAsWhatItRuns() throws {
    func call(_ id: String, _ script: String, _ second: Int) -> [String: Any] {
        [
            "type": "response_item", "timestamp": at(second),
            "payload": ["type": "custom_tool_call", "call_id": id, "name": "exec", "input": script]
        ]
    }
    func came(_ id: String, _ second: Int) -> [String: Any] {
        [
            "type": "response_item", "timestamp": at(second),
            "payload": ["type": "custom_tool_call_output", "call_id": id, "output": "Done"]
        ]
    }
    let patch = #"*** Begin Patch\n*** Update File: /p/notes.txt\n@@\n one\n+say \"hi\"\n*** End Patch"#
    let chat = ConversationTurns.chat(
        inTail: try data([
            call("a", #"const r = await tools.exec_command({"cmd":"rg -g '*.txt' \"a b\"","workdir":"/p"});"#, 1),
            came("a", 2),
            call("b", "const patch = \"\(patch)\";\nawait tools.apply_patch(patch);", 3), came("b", 4)
        ]), cut: false)
    #expect(
        chat.turns.first?.steps == [
            .init(tool: "exec_command", detail: #"rg -g '*.txt' "a b""#, id: "a"),
            .init(tool: "apply_patch", detail: "/p/notes.txt", id: "b")
        ])
    #expect(chat.turns.first?.files == [.init(path: "/p/notes.txt", added: 1, removed: 0)])
}

/// A turn keeps its id as the conversation grows and as more of its start is read, so the view doesn't jump.
@Test func turnsKeepTheirIds() throws {
    func ids(_ lines: [[String: Any]]) throws -> [String] {
        ConversationTurns.chat(inTail: try data(lines), cut: false).turns.map(\.id)
    }
    let all = try ids(claude)
    #expect(Set(all).count == all.count)
    #expect(try ids(Array(claude.prefix(5))) == Array(all.prefix(2)))   // still working: the run goes on
    #expect(try ids(Array(claude.dropFirst())) == Array(all.dropFirst()))   // its start not read
}

/// Whether there is more to read, and whether the file is a conversation Kelp knows.
@Test func aConversationSaysWhatIsLeftOfIt() throws {
    #expect(ConversationTurns.chat(inTail: try data(claude), cut: true).more)
    let long = [said("user", String(repeating: "a", count: 900), 1)] + claude
    let short = ConversationTurns.chat(inTail: try data(long), cut: false, limit: 200)
    #expect(short.more && short.turns.last?.text == "Added.")
    let other = ConversationTurns.chat(inTail: try data([["kind": "turn", "words": "Hi"]]), cut: false)
    #expect(other.turns.isEmpty && !other.known)
}

/// The last words on the model, effort and mode count, those after /model and /effort too, and a subagent's don't. They
/// count from when the answer was asked for, or the command was typed.
@Test(
    arguments: [
        ([:], "claude-opus-5-6", "high", ChatSetup.Mode.plan),
        (["say": "Set model to `Haiku 4.5` for this session only"], "Haiku 4.5", "high", .plan),
        (["say": "Set model to `Sonnet 5.6` for this session only with `low` effort"], "Sonnet 5.6", "low", .plan),
        (["say": "Set effort level to xhigh (this session only): more thinking"], "claude-opus-5-6", "xhigh", .plan),
        (["say": "Kept model as Opus 5.6"], "claude-opus-5-6", "high", .plan),
        (["side": "claude-haiku-4-5"], "claude-opus-5-6", "high", .plan),
        (["side": "<synthetic>", "main": "yes"], "claude-opus-5-6", "high", .plan)
    ] as [([String: String], String, String, ChatSetup.Mode)])
func whatAChatRunsWithIsRead(then: [String: String], model: String, effort: String, mode: ChatSetup.Mode) throws {
    var lines = [
        said("user", "Hi", 1, ["permissionMode": "plan"]),
        ["type": "assistant", "effort": "high", "message": ["model": "claude-opus-5-6", "content": "Hello"]]
    ]
    if let say = then["say"] { lines.append(said("user", "<local-command-stdout>\(say)</local-command-stdout>", 2)) }
    if let side = then["side"] {
        lines.append([
            "type": "assistant", "isSidechain": then["main"] == nil, "message": ["model": side, "content": "x"]
        ])
    }
    var setup = ConversationTurns.chat(inTail: try data(lines), cut: false).setup
    let from = then["say"]?.hasPrefix("Set ") == true ? lines[2] : lines[0]
    #expect(setup?.asked != nil && setup?.asked == JSONL.date(from["timestamp"]))
    setup?.asked = nil
    #expect(setup == ChatSetup(model: model, effort: effort, mode: mode))
}

/// How full Pi's context is, by its own list of models. A failed answer counts nothing, and after a compaction the
/// next answer says.
@Test func aPiChatSaysHowFullItIs() throws {
    let list = try chatScratch("agent/models-store.json")
    try Data(#"{"zai":{"models":[{"id":"glm-5","contextWindow":200000},{"id":"old"}]}}"#.utf8).write(to: list)
    #expect(ModelWindows.pi("zai", "glm-5", in: list) == 200_000 && ModelWindows.pi("zai", "old", in: list) == nil)
    var reader = ChatSetupReader()
    reader.window = { ModelWindows.pi($0, $1, in: list) }
    func answer(_ model: String, _ used: Int) {
        reader.read([
            "type": "message",
            "message": ["role": "assistant", "provider": "zai", "model": model, "usage": ["totalTokens": used]]
        ])
    }
    answer("glm-5", 4084)
    answer("glm-5", 0)
    #expect(reader.setup.context == .init(used: 4084, window: 200_000))
    reader.read(["type": "compaction"])
    #expect(reader.setup.context == nil)
    answer("glm-5", 900)
    #expect(reader.setup.context?.used == 900)
    answer("mine", 950)
    #expect(reader.setup.context == nil)
}

@Test func whatACodexChatRunsWithIsRead() throws {
    let usage: [String: Any] = ["last_token_usage": ["total_tokens": 50], "model_context_window": 200]
    let lines: [[String: Any]] = [
        ["type": "turn_context", "payload": ["model": "gpt-5", "effort": "medium"]],
        ["type": "event_msg", "payload": ["type": "token_count", "info": usage]]
    ]
    let setup = ConversationTurns.chat(inTail: try data(lines), cut: false).setup
    #expect(setup == ChatSetup(model: "gpt-5", effort: "medium", context: .init(used: 50, window: 200)))
}

@Test(arguments: [
    ("on-request", "user", "workspace-write", ChatSetup.Mode.manual),
    ("on-request", "auto_review", "workspace-write", .auto),
    ("never", "user", "danger-full-access", .bypassPermissions), ("never", "user", "workspace-write", .dontAsk)
])
func whoACodexAsksIsRead(approval: String, reviewer: String, sandbox: String, mode: ChatSetup.Mode) throws {
    let payload: [String: Any] = [
        "model": "gpt-5", "approval_policy": approval, "approvals_reviewer": reviewer,
        "sandbox_policy": ["type": sandbox]
    ]
    let chat = ConversationTurns.chat(inTail: try data([["type": "turn_context", "payload": payload]]), cut: false)
    #expect(chat.setup == ChatSetup(model: "gpt-5", mode: mode))
}

/// Codex plans from its command on, given between two turns, until it is told to build. Then it asks whom it did
/// before. Each of the two modes has an effort of its own, and a model may be chosen between two turns as well.
@Test(arguments: [
    (["turn default a high", "set plan a medium"], "a medium plan"), (["turn plan a medium"], "a medium plan"),
    (["turn plan a medium", "turn default a high"], "a high manual"),
    (["turn default a high", "set plan a medium", "set default a high"], "a high manual"),
    (["turn default a high", "set default b low"], "b low manual")
])
func whetherACodexPlansIsRead(lines: [String], runs: String) throws {
    let entries = lines.map { line -> [String: Any] in
        let words = line.split(separator: " ").map(String.init)
        let settings: [String: Any] = [
            "approval_policy": "on-request", "collaboration_mode": ["mode": words[1]], "model": words[2],
            words[0] == "turn" ? "effort" : "reasoning_effort": words[3]
        ]
        return words[0] == "turn"
            ? ["type": "turn_context", "payload": settings]
            : ["type": "event_msg", "payload": ["type": "thread_settings_applied", "thread_settings": settings]]
    }
    let setup = ConversationTurns.chat(inTail: try data(entries), cut: false).setup
    #expect([setup?.model, setup?.effort, setup?.mode?.rawValue] == runs.split(separator: " ").map(String.init))
}

/// A run names each artifact page once, with what was last done there. A failed call, and a page Kelp doesn't know,
/// name none. One it changed and then read, to check it, was changed.
@Test func aRunNamesTheArtifactsItUsed() throws {
    func artifact(_ id: String, _ name: String, _ slug: String, _ second: Int) -> [String: Any] {
        tool(id, "mcp__claude-artifacts__" + name, ["slug": slug], second)
    }
    func page(_ target: String) -> ArtifactItem {
        ArtifactItem(slug: "s", type: "page", title: target, created: 0, target: target)
    }
    let doc = "/p/.kelp/artifacts/doc/doc.md"
    let chat = ConversationTurns.chat(
        inTail: try data([
            artifact("a", "list_files", "notes", 1), result("a", 2),
            artifact("b", "publish_files", "notes", 3), result("b", 4),
            artifact("r", "read_artifact", "notes", 4), result("r", 5),
            tool("c", "Read", ["file_path": doc], 5), result("c", 6),
            artifact("d", "publish_files", "broken", 7), result("d", 8, failed: true),
            artifact("e", "read_artifact", "unknown", 9), result("e", 10)
        ]), cut: false
    ) { touch in
        let target = touch.file ?? touch.service ?? ""
        return target == "unknown" ? nil : .init(item: page(target), doing: touch.doing)
    }
    #expect(
        chat.turns.first?.pages == [
            .init(item: page("notes"), doing: .editing), .init(item: page(doc), doing: .reading)
        ])
    #expect(chat.turns.first?.text == "Read 1 file, used 3 artifacts")
}

/// A step says how many pictures it showed the agent, though their bytes aren't sent.
@Test func aStepCountsItsPictures() throws {
    let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "data": ""]]
    let shown = said(
        "user",
        [["type": "tool_result", "tool_use_id": "r", "content": [["type": "text", "text": "Two"], picture, picture]]], 2
    )
    let chat = ConversationTurns.chat(
        inTail: try data([
            tool("r", "Read", ["file_path": "/p/a.png"], 1), shown, tool("g", "Grep", ["pattern": "x"], 3),
            result("g", 4)
        ]), cut: false)
    #expect(chat.turns.first?.steps?.map(\.pictures) == [2, nil])
}

/// Thinking goes with the step or the words after it, as long as the file keeps its text, and an answer says when its
/// last words came.
@Test func thinkingGoesWithWhatFollowsIt() throws {
    func thought(_ text: String, _ second: Int) -> [String: Any] {
        said("assistant", [["type": "thinking", "thinking": text]], second)
    }
    let chat = ConversationTurns.chat(
        inTail: try data([
            said("user", "Hi", 1), thought("Look first.", 5), tool("g", "Grep", ["pattern": "x"], 6), result("g", 7),
            thought("Found it.", 9), said("assistant", [["type": "text", "text": "One."]], 10), thought("", 12),
            said("assistant", [["type": "text", "text": "Two."]], 14)
        ]), cut: false)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent])
    #expect(chat.turns.map(\.thought?.text) == [nil, "Look first.\n\nFound it.", nil])
    #expect(chat.turns[1].thought?.seconds == 6)
    #expect(chat.turns[2].ended == JSONL.date(at(14)))
}

/// Codex tells of a thought in an event, the moment before it writes it down. It took the time since what came before.
@Test func aThoughtOfCodexsIsAsLongAsItTook() throws {
    func line(_ type: String, _ payload: [String: Any], _ second: Int) -> [String: Any] {
        ["type": type, "timestamp": at(second), "payload": payload]
    }
    let hi: [String: Any] = ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Hi"]]]
    let call: [String: Any] = ["type": "function_call", "call_id": "c", "name": "exec_command", "arguments": "{}"]
    let chat = ConversationTurns.chat(
        inTail: try data([
            line("response_item", hi, 1), line("event_msg", ["type": "item_completed"], 18),
            line("response_item", ["type": "reasoning", "summary": [["text": "Look first."]]], 18),
            line("response_item", call, 19)
        ]), cut: false)
    #expect(chat.turns.last?.thought == .init(text: "Look first.", seconds: 17))
}

/// A prompt's pictures show with it, one sent without words too, and can be asked for.
@Test func aPromptKeepsItsPictures() throws {
    let png = Data([0x89, 0x50])
    let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "data": png.base64EncodedString()]]
    let file = try data([
        said("user", [["type": "text", "text": "Why?"], picture], 1), said("assistant", "Because.", 2),
        said("user", [picture], 3)
    ])
    let chat = ConversationTurns.chat(inTail: file, cut: false)
    #expect(chat.turns.map(\.text) == ["Why?", "Because.", ""])
    #expect(chat.turns.map { $0.steps?.first?.pictures } == [1, nil, 1])
    let step = try #require(chat.turns[0].steps?.first?.id)
    #expect(StepResult.read(step, picture: 0, inTail: file)?.picture == png)
    #expect(ConversationTurns.last(inTail: file).map(\.text) == ["Why?", "Because."])   // the phone shows words
}

private func command(_ name: String, _ args: String = "") -> String {
    "<command-name>/\(name)</command-name>\n<command-message>\(name)</command-message>\n<command-args>\(args)</command-args>"
}
private func local(_ text: String, _ second: Int) -> [String: Any] {
    ["type": "system", "subtype": "local_command", "timestamp": at(second), "content": text]
}
private func printed(_ text: String) -> String { "<local-command-stdout>\(text)</local-command-stdout>" }
private let compacted = """
    \u{1B}[2mCompacted (ctrl+o to see full summary)\u{1B}[22m
    \u{1B}[2mPreCompact [kelp hook compacting] completed successfully\u{1B}[22m
    \u{1B}[2mPreCompact [mine.sh] completed successfully\u{1B}[22m
    """

/// A slash command that prints is a prompt with its answer. One that only chose the model, opened a screen or cleared
/// the chat leaves nothing.
@Test(
    arguments: [
        ([command("recap"), printed("\u{1B}[1mAll\u{1B}[22m done")], ["/recap", "All done"]),
        ([command("goal", "ship it"), printed("Goal set: ship it")], ["/goal ship it", "Goal set: ship it"]),
        ([command("model"), printed("Set model to Opus")], []),
        ([command("effort", "high"), printed("Set effort")], []),
        ([command("resume"), printed("Resume cancelled")], []), ([command("clear")], []),
        ([command("rename", "Retries"), printed("Renamed")], ["/rename Retries", "Renamed"]),
        ([command("rename", "Retries (fork)"), printed("Renamed")], []),   // Kelp's own, as it copied the chat
        ([command("rename", "Retries" + ForkPoints.unseen), printed("Renamed")], []),
        ([command("clear"), printed("")], []), ([command("color", "red")], []),
        (
            [command("compact"), printed(compacted)],
            ["/compact", "Compacted\nPreCompact [mine.sh] completed successfully"]
        ),
        (["<command-message>init</command-message>\n<command-name>/init</command-name>"], ["/init"])
    ] as [([String], [String])])
func whatACommandPrintsIsItsAnswer(lines: [String], shown: [String]) throws {
    for asSystem in [true, false] {
        let entries = lines.enumerated().map { asSystem ? local($1, $0) : said("user", $1, $0) }
        let chat = ConversationTurns.chat(inTail: try data(entries), cut: false)
        #expect(chat.turns.map(\.text) == shown && chat.known)
        #expect(chat.turns.map(\.printed) == Array([nil, .plain].prefix(shown.count)))
        #expect(ConversationTurns.last(inTail: try data(entries)).allSatisfy { $0.role == .user })   // not on the phone
    }
}

/// The agent's next words are its own, not more of what the command printed; and /context shows its table.
@Test func contextShowsItsTable() throws {
    let page = """
        ## Context Usage

        **Model:** claude-haiku-5-5
        **Tokens:** 51.6k / 400k (13%)

        ### Estimated usage by category

        | Category | Tokens |
        |---|---|
        | Skills | 9.4k |

        ### MCP Tools

        | Tool | Tokens |
        """
    let chat = ConversationTurns.chat(
        inTail: try data([
            said("user", "Hi", 1), said("assistant", [["type": "text", "text": "Hello."]], 2),
            local(command("context"), 3), local(printed("⛁ ⛁"), 4), said("user", page, 5, ["isMeta": true]),
            said("assistant", [["type": "text", "text": "More."]], 6)
        ]), cut: false)
    let table = "**51.6k of 400k tokens used**\n\n| Category | Tokens |\n|---|---|\n| Skills | 9.4k |"
    #expect(chat.turns.map(\.text) == ["Hi", "Hello.", "/context", table, "More."])
    #expect(chat.turns.map(\.printed) == [nil, nil, nil, .markdown, nil])
}

/// A long message is cut to its start and ends in "…"; a bigger read has it whole, under the same id.
@Test func aLongMessageIsWholeInABiggerRead() throws {
    let long = String(repeating: "word ", count: 5000) + "end"
    let lines = try data([said("user", long, 1), said("assistant", [["type": "text", "text": "Done."]], 2)])
    let short = try #require(ConversationTurns.chat(inTail: lines, cut: false).turns.first)
    let whole = try #require(ConversationTurns.chat(inTail: lines, cut: false, limit: 4 << 20).turns.first)
    #expect(short.text.hasSuffix("…") && short.text.utf8.count < long.utf8.count)
    #expect(whole.text == long && whole.id == short.id)
}
