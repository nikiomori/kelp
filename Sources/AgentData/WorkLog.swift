import Core
import Foundation

/// The prompts and tool calls of one conversation file, read a piece at a time: Claude Code's transcript (or one of its
/// subagents'), or Codex's rollout. The caller hands it the bytes the file grew by, so a long transcript is read once.
/// What the tools printed is skipped; only whether a call failed, and an edit's line counts, are kept.
public struct WorkLog: Sendable {
    // Made once: a literal is parsed again each time its line runs (`HeldRegex`).
    static let exitCodeLine = HeldRegex(/^Exit code (-?\d+)/)
    static let processExited = HeldRegex(/Process exited with code (-?\d+)/)
    static let exitCodeColon = HeldRegex(/^Exit code: (-?\d+)/)
    private static let shellPatch = HeldRegex(/apply_patch\s*<<\s*(['"]?)(\w+)\1\s*/)
    static let scriptPatch = HeldRegex(/"\*\*\* Begin Patch(?:[^"\\]|\\.)*"|`\*\*\* Begin Patch[^`]*`/)
    private static let aborted = HeldRegex(
        /(?:Wall time: [\d.]+ seconds\n)?aborted by user(?: after [\d.]+s)?/)
    static let scriptCommand = HeldRegex(/\bcmd"?\s*:\s*("(?:[^"\\]|\\.)*"|`[^`]*`)/)

    public typealias NotRun = SessionConversation.Step.NotRun

    public struct Prompt: Sendable, Equatable {
        public var text: String, at: Date
    }

    /// A tool call, with the few arguments a map needs.
    public struct Call: Sendable, Equatable {
        public var id: String, tool: String, at: Date
        /// The folder the agent was in.
        public var cwd: String?
        public var path: String?, command: String?, url: String?, pattern: String?, query: String?
        /// A subagent's kind and task (Task, Agent).
        public var kind: String?, task: String?
        /// The page of an artifact tool's call, by its id or link.
        public var slug: String?
        /// How many pictures its result showed the agent.
        public var pictures = 0
        /// Codex's patch text.
        public var patch: String?
        public var failed = false, added = 0, removed = 0
        /// The lines of a file it writes that looks new (`WorkLog+Pi`).
        var fresh: Int?
        /// Why it never ran. It is `failed` then too: it touched nothing.
        public var notRun: NotRun?
        /// When its result came back.
        public var done: Date?
        /// A failed command's exit code, when its result says one.
        public var exit: Int?
        /// The tokens of the request that made the call (Claude Code's; Codex's rollout doesn't say per call).
        public var tokensIn: Int?, tokensOut: Int?
        /// The agents it started (`WorkLog+Helpers`).
        public var helpers: [SessionConversation.Helper] = []
    }

    public private(set) var prompts: [Prompt] = []
    public private(set) var calls: [Call] = []
    /// The folder the conversation began in.
    public private(set) var cwd: String?
    /// Bytes read so far that ended in a whole line. The caller reads from here next time.
    public private(set) var offset: UInt64 = 0
    private var byId: [String: Int] = [:]
    private var lastAt = Date.distantPast
    /// Whether commands are kept as they were written (`add`).
    private var whole = false

    public init() {}

    /// The command of the call `id`, whole, from the line its agent wrote the call in.
    static func command(of id: String, in line: Data) -> String? {
        var log = WorkLog()
        log.whole = true
        log.read(line + [10])
        return log.calls.first { $0.id == id }?.command
    }

    /// Reads the bytes that follow what was read before. A last line without its newline is left for next time.
    public mutating func read(_ data: Data) {
        guard let end = data.lastIndex(of: 10) else { return }
        offset += UInt64(end - data.startIndex + 1)
        for line in JSONL.lines(data[data.startIndex...end]) {
            guard let entry = JSONL.object(line) else { continue }
            let at = JSONL.date(entry["timestamp"]) ?? lastAt
            lastAt = at
            if cwd == nil { cwd = entry["cwd"] as? String }
            switch entry["type"] as? String {
            case "user": claudeUser(entry, at: at)
            case "assistant": claudeAssistant(entry, at: at)
            case "session_meta", "turn_context":
                if cwd == nil { cwd = (entry["payload"] as? [String: Any])?["cwd"] as? String }
            case "event_msg":
                let payload = entry["payload"] as? [String: Any] ?? [:]
                if let item = payload["item"] as? [String: Any] {
                    codexHelper(item, at: at)
                    codexItem(item)
                }
                if payload["type"] as? String == "user_message",
                    let text = (payload["message"] as? String).flatMap(JSONL.typed)
                {
                    note(prompt: text, at: at)
                }
            case "message": pi(entry["message"] as? [String: Any] ?? [:], at: at)
            case "attachment": claudeNotice((entry["attachment"] as? [String: Any])?["prompt"], at: at)
            case "custom", "custom_message": piNotice(entry, at: at)
            case "response_item": codex(entry["payload"] as? [String: Any] ?? [:], at: at)
            default: break
            }
        }
    }

    mutating func note(prompt text: String, at: Date) {
        prompts.append(Prompt(text: String(text.prefix(500)), at: at))
    }
    /// Which call started each agent, by the agent's id, and by the path Codex names it by.
    var starters: [String: String] = [:]
    /// The calls of Codex's whose patch is in.
    private var patched: Set<String> = []
    mutating func change(_ id: String, _ body: (inout Call) -> Void) { if let index = byId[id] { body(&calls[index]) } }
    func call(_ id: String) -> Call? { byId[id].map { calls[$0] } }

    // MARK: Claude Code

    private mutating func claudeUser(_ entry: [String: Any], at: Date) {
        guard entry["isMeta"] as? Bool != true, entry["isCompactSummary"] as? Bool != true,
            let message = entry["message"] as? [String: Any]
        else { return }
        let content = message["content"]
        let blocks = content as? [[String: Any]] ?? []
        let results = blocks.filter { $0["type"] as? String == "tool_result" }
        if results.isEmpty {
            claudeNotice(content, at: at)
            if entry["isSidechain"] as? Bool != true, let text = JSONL.promptText(content) {
                note(prompt: text, at: at)
            }
            return
        }
        let detail = entry["toolUseResult"] as? [String: Any]
        for result in results {
            guard let id = result["tool_use_id"] as? String, let index = byId[id] else { continue }
            calls[index].done = at
            calls[index].pictures = Self.pictures(result["content"])
            if result["is_error"] as? Bool == true || detail?["interrupted"] as? Bool == true {
                calls[index].failed = true
                calls[index].exit = Self.exitCode(result["content"])
                calls[index].notRun = Self.notRun(entry, JSONL.texts(result["content"]).first ?? "")
            }
            if results.count == 1, let detail { Self.count(detail, into: &calls[index]) }
            if !calls[index].helpers.isEmpty { claudeHelper(of: index, detail, at: at) }
        }
    }

    /// Why a call never ran, by the marks beside its result. One that was stopped as it ran has the user's no too.
    private static func notRun(_ entry: [String: Any], _ words: String) -> NotRun? {
        switch entry["toolDenialKind"] as? String {
        case "user-rejected" where entry["toolCallEnded"] as? String != "stopped_during_run": .denied
        case "permission-rule" where words == SessionPermissionWait.denied: .denied   // else a rule's no
        case "cancelled" where words.hasPrefix("[Tool call skipped: "): .skipped
        default: nil
        }
    }

    private mutating func claudeAssistant(_ entry: [String: Any], at: Date) {
        let message = entry["message"] as? [String: Any]
        guard let content = message?["content"] as? [[String: Any]] else { return }
        // Every line of one request repeats its usage, so each call names its request's tokens once.
        let usage = message?["usage"] as? [String: Any]
        let read = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].compactMap {
            usage?[$0] as? Int
        }
        for block in content where block["type"] as? String == "tool_use" {
            guard let id = block["id"] as? String, let tool = block["name"] as? String, byId[id] == nil else {
                continue
            }
            let input = block["input"] as? [String: Any] ?? [:]
            var call = Call(id: id, tool: tool, at: at, cwd: entry["cwd"] as? String ?? cwd)
            call.path = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String
            call.command = input["command"] as? String
            call.url = input["url"] as? String
            call.pattern = input["pattern"] as? String
            call.query = (input["query"] ?? input["question"]) as? String
            call.kind = input["subagent_type"] as? String
            call.slug = input["slug"] as? String
            call.task = (input["description"] ?? input["prompt"]) as? String
            if tool == "AskUserQuestion", let first = (input["questions"] as? [[String: Any]])?.first {
                call.query = first["question"] as? String
            }
            if tool == "Agent" || tool == "Task" { call.helpers = [Self.helper(input, of: call)] }
            if !read.isEmpty { call.tokensIn = read.reduce(0, +) }
            call.tokensOut = usage?["output_tokens"] as? Int
            add(call)
        }
    }

    static func pictures(_ content: Any?) -> Int {
        (content as? [[String: Any]])?.count { ["image", "input_image"].contains($0["type"] as? String) } ?? 0
    }

    /// A failed command's exit code from its result's text, which starts "Exit code 1".
    static func exitCode(_ content: Any?) -> Int? {
        let text =
            content as? String
            ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
        return text?.firstMatch(of: Self.exitCodeLine.regex).flatMap { Int($0.1) }
    }

    /// An edit's lines from its result: a patch's + and − lines, or a new file's lines.
    private static func count(_ detail: [String: Any], into call: inout Call) {
        if let hunks = detail["structuredPatch"] as? [[String: Any]], !hunks.isEmpty {
            for line in hunks.flatMap({ $0["lines"] as? [String] ?? [] }) {
                if line.hasPrefix("+") { call.added += 1 } else if line.hasPrefix("-") { call.removed += 1 }
            }
        } else if detail["type"] as? String == "create", let text = detail["content"] as? String {
            call.added = ChatLines.lines(text).count
        }
    }

    // MARK: Codex

    private mutating func codex(_ payload: [String: Any], at: Date) {
        let type = payload["type"] as? String ?? ""
        switch type {
        case "function_call", "custom_tool_call", "local_shell_call":
            let id = payload["call_id"] as? String ?? payload["id"] as? String ?? UUID().uuidString
            let name = payload["name"] as? String ?? (type == "local_shell_call" ? "shell" : "tool")
            guard !ConversationTurns.asides.contains(name) else { return }
            let raw = payload["arguments"] ?? payload["input"] ?? payload["action"]
            let args = (raw as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? raw as? [String: Any] ?? [:]
            let folder = (args["workdir"] ?? args["working_directory"]) as? String
            var call = Call(id: id, tool: name, at: at, cwd: folder ?? cwd)
            let command = args["command"] ?? args["cmd"]
            call.command = (command as? [String]).map(Self.unwrapShell) ?? command as? String
            if name == "apply_patch" {
                // The JSON tool's patch is its `input`; the freeform tool's is the call's text itself.
                call.patch = args["input"] as? String ?? args["patch"] as? String ?? raw as? String
            } else if let patch = Self.patch(inShell: args) {
                (call.tool, call.patch, call.command) = ("apply_patch", patch, nil)
            }
            if name == "exec", let script = raw as? String { Self.read(script: script, into: &call) }
            call.path = args["path"] as? String
            call.helpers = Self.codexHelpers(args, of: call)
            if !call.helpers.isEmpty { call.tool = "Agent" }
            add(call)
        case "message", "agent_message": codexReport(payload, at: at)
        case "function_call_output", "custom_tool_call_output":
            guard let id = payload["call_id"] as? String, let index = byId[id] else { return }
            calls[index].done = at
            let output = payload["output"]
            if calls[index].helpers.first?.id == id {   // none was started
                calls[index].helpers[0].ended = at
                calls[index].helpers[0].failed = true
                calls[index].helpers[0].report = Self.firstLine(output as? String)
            }
            calls[index].pictures = Self.pictures(output)
            let meta =
                ((output as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? output as? [String: Any])?[
                    "metadata"] as? [String: Any]
            // Older rollouts give JSON with `metadata.exit_code`; newer ones plain text ending "Process exited with
            // code N".
            let text = output as? String
            let exited = text?.firstMatch(of: Self.processExited.regex)
            let plain = (exited ?? text?.firstMatch(of: Self.exitCodeColon.regex)).flatMap { Int($0.1) }
            if let code = meta?["exit_code"] as? Int ?? plain, code != 0 {
                calls[index].failed = true
                calls[index].exit = code
            }
            if let patch = calls[index].patch {
                Self.count(patch: patch, into: &calls[index])
                // A patch takes time only to wait for the user's answer, and one they said no to has no item.
                if !patched.contains(id), text?.wholeMatch(of: Self.aborted.regex) != nil {
                    (calls[index].failed, calls[index].notRun) = (true, .denied)
                }
            }
        case "web_search_call":
            var call = Call(id: payload["id"] as? String ?? UUID().uuidString, tool: "WebSearch", at: at, cwd: cwd)
            call.query = (payload["action"] as? [String: Any])?["query"] as? String
            call.done = at   // written once it is over
            add(call)
        default: break
        }
    }

    /// What became of what a call asked to do, which the call's own result doesn't tell: a command that the user said
    /// no to, or that Codex left out after one, and a patch that is in. What a script asked to do has a name that isn't
    /// the call's, so it is known by its command or its files.
    private mutating func codexItem(_ item: [String: Any]) {
        let command = item["command"] as? [String]
        let files = (item["changes"] as? [String: Any]).map { Array($0.keys) } ?? []
        guard command != nil || !files.isEmpty, let id = item["id"] as? String,
            let index = byId[id] ?? script(command, files)
        else { return }
        if item["status"] as? String == "declined" { (calls[index].failed, calls[index].notRun) = (true, .denied) }
        if !files.isEmpty { patched.insert(calls[index].id) }
    }

    /// The call at work whose script asked for this command, or to change these files.
    private func script(_ command: [String]?, _ files: [String]) -> Int? {
        let command = command.map { Self.kept(Self.unwrapShell($0)) }
        return calls.lastIndex { call in
            guard call.done == nil else { return false }
            if let command { return call.command == command }
            let own = WorkMap.Builder.patchFiles(call.patch ?? "").map(\.0)
            return files.contains { own.contains(where: $0.hasSuffix) }
        }
    }

    /// Codex's code mode runs its tools from a JavaScript script (`exec`): the call is the patch the script holds, else
    /// the first command it runs.
    private static func read(script: String, into call: inout Call) {
        func text(_ literal: Substring) -> String? {   // "…" as JSON has it, or `…` as it stands
            guard literal.hasPrefix("\"") else { return String(literal.dropFirst().dropLast()) }
            return JSONL.object(Data("{\"text\":\(literal)}".utf8))?["text"] as? String
        }
        if let patch = script.firstMatch(of: Self.scriptPatch.regex) {
            (call.tool, call.patch) = ("apply_patch", text(patch.output))
        } else if let command = script.firstMatch(of: Self.scriptCommand.regex) {
            (call.tool, call.command) = ("exec_command", text(command.1))
        }
    }

    /// The patch a call hands to `apply_patch` through the shell, as a model without that tool does and older rollouts
    /// have it: `apply_patch <<'EOF'`, `["apply_patch", "<patch>"]`. Codex takes it as an edit, too. With anything else
    /// before the patch or after it, it is a command like any other: what else it does must be told.
    static func patch(inShell args: [String: Any]?) -> String? {
        let sent = args?["command"] ?? args?["cmd"]
        func lines(_ text: String) -> [String] {
            text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        }
        var patch: [String]
        if let argv = sent as? [String], argv.count == 2, argv[0] == "apply_patch" {
            patch = lines(argv[1])
        } else {
            guard let command = (sent as? [String]).map(unwrapShell) ?? sent as? String else { return nil }
            patch = lines(command)
            // The shell takes what comes after the first line with the closing word as commands.
            guard let word = patch.removeFirst().wholeMatch(of: shellPatch.regex)?.output.2,
                patch.firstIndex(of: String(word)) == patch.count - 1
            else { return nil }
            patch.removeLast()
        }
        guard patch.first == "*** Begin Patch", patch.last == "*** End Patch" else { return nil }
        return patch.joined(separator: "\n")
    }

    /// The patch a script holds, whole.
    static func patch(inScript script: String) -> String? {
        var call = Call(id: "", tool: "", at: .distantPast)
        read(script: script, into: &call)
        return call.patch
    }

    /// Codex runs `["bash", "-lc", "<script>"]`; the script is the command.
    private static func unwrapShell(_ argv: [String]) -> String {
        if argv.count == 3, ["bash", "sh", "zsh"].contains((argv[0] as NSString).lastPathComponent),
            argv[1].hasPrefix("-")
        {
            return argv[2]
        }
        return argv.joined(separator: " ")
    }

    private static func count(patch: String, into call: inout Call) {
        for line in patch.split(separator: "\n") {   // kept compact: `+` and `-` for each changed line
            if line.hasPrefix("+") { call.added += 1 } else if line.hasPrefix("-") { call.removed += 1 }
        }
    }

    /// Keeps a call as small as the map needs it, since a session's calls stay in memory while its map is shown: a
    /// command without its heredocs' text (`cat > f <<EOF` holds a whole file), a task's first words, a patch's file
    /// lines and one character of each changed line (what `WorkMap.patchFiles` counts).
    mutating func add(_ call: Call) {
        var call = call
        if !whole { call.command = call.command.map(Self.kept) }
        call.task = call.task.map { String($0.prefix(200)) }
        call.query = call.query.map { String($0.prefix(200)) }
        call.patch = call.patch.map { Self.compact(patch: $0) }
        byId[call.id] = calls.count
        calls.append(call)
    }

    /// The most of a command kept: past it, what it names is left out of the map.
    static let longest = 4000
    private static func kept(_ command: String) -> String {
        String(ShellTouches.withoutHeredocs(command).prefix(longest))
    }

    static func compact(patch: String) -> String {
        patch.split(separator: "\n").compactMap { line in
            line.hasPrefix("***") ? String(line) : line.first.flatMap { "+-".contains($0) ? String($0) : nil }
        }.joined(separator: "\n")
    }
}
