import Core
import Foundation

/// A conversation as someone away from the terminal reads it, on the phone's page. It holds what the user asked, what
/// the agent said, and one line for each run of tools in between, summed up the way the agent's terminal does ("Read 3
/// files, ran 1 command"). It reads the files of Claude Code, Codex, pi and oh-my-pi, and those
/// `ChatLines` rewrites.
public enum ConversationTurns {
    // Made once: a literal is parsed again each time its line runs (`HeldRegex`).
    private static let patchFile = HeldRegex(/(?m)^(?:\[([^\r\n]+)#[0-9A-F]{4}\]|@@:open[ \t]+([^\r\n]+?))[ \t]*\r?$/)
    static let scriptFile = HeldRegex(/\*\*\* (?:Update|Add|Delete) File: ([^\\\n"]+)/)

    /// The files a patch names, each once: "*** Update File: a.swift", or an oh-my-pi's "[a.swift#1A2B]" or
    /// "@@:open a.swift", by the model it runs.
    static func files(ofPatch patch: String) -> [String] {
        let named =
            patch.hasPrefix("*** Begin Patch")
            ? patch.matches(of: scriptFile.regex).map { String($0.1) }
            : patch.matches(of: patchFile.regex).compactMap { ($0.1 ?? $0.2).map(String.init) }
        return named.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    public struct Turn: Equatable, Sendable {
        public enum Role: String, Sendable { case user, did, agent }
        public var role: Role, text: String
        /// When the user asked, as the file has it (ISO 8601).
        public var at: String?
        /// The calls of a run of tools, where they were asked for.
        public var steps: [SessionConversation.Step]?
        public init(role: Role, text: String, at: String? = nil, steps: [SessionConversation.Step]? = nil) {
            self.role = role
            self.text = text
            self.at = at
            self.steps = steps
        }
    }

    /// Returns the last turns of the conversation in `url` that fit in `limit` bytes of text, oldest first. Only the
    /// last megabytes of a long file are read. A turn longer than a quarter of the limit is cut: what the agent said
    /// keeps its end, and what the user asked keeps its start. `steps` reads the calls of each run of tools as well.
    public static func last(in url: URL, limit: Int = 256 << 10, steps: Bool = false) -> [Turn] {
        ChatLines.read(url, count: 4 << 20).map { last(inTail: $0.data, limit: limit, steps: steps) } ?? []
    }

    /// Does the same with the last bytes of a conversation file that were read elsewhere (for a remote project, on its
    /// host).
    public static func last(inTail data: Data, limit: Int = 256 << 10, steps: Bool = false) -> [Turn] {
        var reader = Reader()
        for line in JSONL.lines(data) { if let entry = JSONL.object(line) { reader.read(entry) } }
        reader.endRun()
        if steps {
            let calls = calls(in: data)
            for (index, source) in reader.sources.enumerated() where reader.turns[index].role == .did {
                let made = source.calls.compactMap { calls[$0] }.map(step)
                reader.turns[index].steps = made.isEmpty ? nil : made
            }
        }
        return fitting(reader.turns.filter { !$0.text.isEmpty }, limit: limit)
    }

    /// The last of `turns` that fit in `limit` bytes of text, long ones cut (`last`).
    public static func fitting(_ turns: [Turn], limit: Int) -> [Turn] {
        let perTurn = limit / 4
        guard perTurn > 0 else { return [] }
        let ellipsis = perTurn >= "…".utf8.count ? "…" : ""
        var left = limit, kept: [Turn] = []
        for var turn in turns.reversed() {
            if turn.text.utf8.count > perTurn {
                var room = perTurn - ellipsis.utf8.count
                func fits(_ character: Character) -> Bool {
                    room -= character.utf8.count
                    return room >= 0
                }
                if turn.role == .user {
                    turn.text = turn.text.prefix(while: fits) + ellipsis
                } else {
                    let suffix = turn.text.reversed().prefix(while: fits)
                    turn.text = ellipsis + String(suffix.reversed())
                }
                guard !turn.text.isEmpty else { break }
            }
            left -= turn.text.utf8.count
            guard left >= 0 else { break }
            kept.append(turn)
        }
        return kept.reversed()
    }

    /// Reads one file's lines in order. Words become turns, and the tools used between them become one `did` line.
    struct Reader {
        var turns: [Turn] = []
        /// Where each of `turns` came from, for the chat view (`chat(inTail:cut:limit:)`).
        var sources: [Source] = []
        /// Slash commands and what they print are turns too, as in the chat view.
        var commands = false
        /// A command whose output, if it has any, is in the entries after it.
        private var command: String?
        /// Whether any entry was one of a conversation's, said by someone or not.
        var known = false
        private var run = Run()
        /// The calls nothing came of yet, and the run without its edits among them.
        var waiting: Set<String> = []
        private var settled = Run()
        private var at: String?   // the entry's being read
        private var before: String?   // the entry's before it
        private var thought: SessionConversation.Thought?   // not followed by a step or words yet
        /// The most of a run's thinking kept.
        static let longestThought = 20_000

        struct Source {
            /// The time of the entry it began with, as the file has it.
            var at: String?
            /// The calls of a run of tools, by id, and the files it changed.
            var calls: [String] = [], edited: [String] = []
            /// When its last words were written, and how many pictures a prompt came with.
            var ended: String?, pictures = 0
            var thought: SessionConversation.Thought?
            var printed: SessionConversation.Turn.Printed?
            /// The run's line while its edits wait to be allowed.
            var asking: String?
        }

        /// Reads a Claude Code transcript entry, a pi/oh-my-pi session message, or a Codex response item.
        mutating func read(_ entry: [String: Any]) {
            let payload = entry["payload"] as? [String: Any], at = entry["timestamp"] as? String
            before = self.at
            self.at = at
            known = known || ["user", "assistant", "message", "response_item"].contains(entry["type"] as? String)
            if commands, readCommand(entry) { return }
            switch (entry["type"] as? String, payload?["type"] as? String) {
            case (let role?, _) where role == "user" || role == "assistant":
                // A subagent's lines, Claude Code's own notes and a compaction's summary are skipped, because no one
                // said them.
                guard entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true,
                    entry["isCompactSummary"] as? Bool != true
                else { return }
                say(role, (entry["message"] as? [String: Any])?["content"], at: at)
            case ("message", _):
                if let message = entry["message"] as? [String: Any] { readPi(message, at: at) }
            case ("response_item", "message"?): say(payload?["role"] as? String, payload?["content"], at: at)
            case ("response_item", "reasoning"?): think(JSONL.texts(payload?["summary"]).joined(separator: "\n\n"))
            case ("response_item", let kind?) where kind.hasSuffix("_call"):
                let sent = payload?["arguments"] ?? payload?["input"] ?? payload?["action"]
                let name = payload?["name"] as? String ?? (kind == "local_shell_call" ? "shell" : nil)
                called(payload?["call_id"] ?? payload?["id"], at: at) {
                    $0.used(name, (sent as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? sent)
                }
            default: break
            }
        }

        /// Reads a line about one of Claude Code's slash commands: the command, or what it printed. A command that
        /// starts a turn is a prompt, and names its message first.
        private mutating func readCommand(_ entry: [String: Any]) -> Bool {
            let type = entry["type"] as? String
            guard type == "user" || type == "system" && entry["subtype"] as? String == "local_command",
                entry["isSidechain"] as? Bool != true,
                let text = (entry["message"] as? [String: Any])?["content"] as? String ?? entry["content"] as? String
            else { return false }
            if text.hasPrefix("<command-"), let name = text.firstMatch(of: JSONL.commandName.regex)?.1 {
                known = true
                let rest = text.firstMatch(of: JSONL.commandArgs.regex)?.1 ?? ""
                let line = [name, rest].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.joined(separator: " ")
                command = nil
                if text.hasPrefix("<command-message>") {
                    add(line, role: .user, at: at)
                } else if let (name, rest) = ClaudeCommands.parse(line), !ClaudeCommands.choices.contains(name),
                    name != "clear", !rest.isEmpty || !ClaudeCommands.opensScreen(name),
                    name != "rename" || !rest.hasSuffix(ForkPoints.mark)   // Kelp's own, as it made the copy
                {
                    command = line
                }
                return true
            }
            if let printed = JSONL.printed(text) {
                known = true
                if let command, !printed.isEmpty {
                    add(command, role: .user, at: at)
                    add(printed, role: .agent, printed: .plain)
                }
                command = nil
                return true
            }
            // After /context's drawing comes the same as Markdown, for the agent: its first table is the chat's.
            if entry["isMeta"] as? Bool == true, sources.last?.printed == .plain, turns.count > 1,
                turns[turns.count - 2].text == "/context", let table = JSONL.contextTable(text)
            {
                turns[turns.count - 1].text = table
                sources[sources.count - 1].printed = .markdown
                return true
            }
            return false
        }

        private mutating func readPi(_ message: [String: Any], at: String?) {
            let content = message["content"]
            switch message["role"] as? String {
            case "user":
                // oh-my-pi can persist a synthetic continuation with a user role.
                guard message["synthetic"] as? Bool != true else { return }
                if let raw = content as? String {
                    if let text = JSONL.typed(raw) { add(text, role: .user, at: at) }
                } else {
                    let items = content as? [[String: Any]] ?? []
                    let text = items.lazy.compactMap { item -> String? in
                        guard item["type"] as? String == "text", let raw = item["text"] as? String else { return nil }
                        return JSONL.typed(raw)
                    }.joined(separator: "\n\n")
                    add(text, role: .user, at: at, pictures: WorkLog.pictures(items))
                }
            case "assistant":
                for item in content as? [[String: Any]] ?? [] {
                    switch item["type"] as? String {
                    case "thinking": think(item["thinking"] as? String)
                    case "text":
                        if let raw = item["text"] as? String, let text = Self.said(raw) { add(text, role: .agent) }
                    case "toolCall":
                        let name = item["name"] as? String, sent = item["arguments"] as? [String: Any]
                        // What a question's form explains is said as much as the rest (`AskForm`).
                        if name == "ask", let form = (sent?["html"] as? String).flatMap(AskForm.init) {
                            add(form.about, role: .agent)
                        }
                        called(item["id"], at: at) { $0.usedPi(name, sent) }
                    default: break
                    }
                }
            default: break
            }
        }

        private mutating func say(_ role: String?, _ content: Any?, at: String?) {
            guard role == "user" || role == "assistant" else { return }
            let items = content as? [[String: Any]] ?? []
            for item in items where item["type"] as? String == "thinking" { think(item["thinking"] as? String) }
            let texts = JSONL.texts(content)
            let text = texts.compactMap(role == "user" ? JSONL.typed : Self.said).joined(separator: "\n\n")
            add(
                text, role: role == "user" ? .user : .agent, at: role == "user" ? at : nil,
                pictures: role == "user" ? WorkLog.pictures(items) : 0)
            for item in items where item["type"] as? String == "tool_use" {
                called(item["id"], at: at) { $0.used(item["name"] as? String, item["input"]) }
            }
        }

        private mutating func called(_ id: Any?, at: String?, _ use: (inout Run) -> Void) {
            use(&run)
            run.note(call: id, at: at)
            var one = Run()
            use(&one)
            if let id = id as? String, waiting.contains(id), !one.edited.isEmpty {
                settled.wanted += one.edited.filter { !settled.wanted.contains($0) }
            } else {
                use(&settled)
            }
        }

        /// Thinking belongs to the step or the words after it. Many files say only that there was some, with no text.
        private mutating func think(_ text: String?) {
            guard let text = text.flatMap(Self.said) else { return }
            let took = JSONL.date(at).flatMap { end in JSONL.date(before).map { max(0, end.timeIntervalSince($0)) } }
            let all = [thought?.text, text].compactMap { $0 }.joined(separator: "\n\n")
            thought = .init(
                text: String(all.prefix(Self.longestThought)), seconds: (thought?.seconds ?? 0) + (took ?? 0))
        }

        private mutating func add(
            _ text: String, role: Turn.Role, at: String? = nil, pictures: Int = 0,
            printed: SessionConversation.Turn.Printed? = nil
        ) {
            guard !text.isEmpty || pictures > 0 else { return }
            endRun()
            if role == .agent, printed == nil, sources.last?.printed == nil, turns.last?.role == .agent,
                let last = turns.indices.last
            {
                turns[last].text += "\n\n" + text
                sources[last].ended = self.at
            } else {
                turns.append(Turn(role: role, text: text, at: at))
                sources.append(
                    Source(
                        at: self.at, ended: self.at, pictures: pictures, thought: role == .agent ? thought : nil,
                        printed: printed))
                thought = nil
            }
        }

        /// The tools used since the last words, as one line.
        mutating func endRun() {
            if let line = run.line {
                turns.append(Turn(role: .did, text: line))
                sources.append(
                    Source(
                        at: run.at, calls: run.calls, edited: run.edited, thought: thought,
                        asking: settled.wanted.isEmpty ? nil : settled.line))
                thought = nil
            }
            (run, settled) = (Run(), Run())
        }

        private static func said(_ raw: String) -> String? {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }

    /// Counts the tools an agent used in a row, grouped by what they did.
    struct Run {
        var patterns = 0, commands = 0, others = 0
        var read: [String] = [], edited: [String] = [], artifacts: [String] = []
        /// The files it waits to be allowed to edit.
        var wanted: [String] = []
        /// The ids of the calls, and when the first was made.
        var calls: [String] = [], at: String?

        mutating func note(call id: Any?, at: String?) {
            if self.at == nil { self.at = at }
            if let id = id as? String { calls.append(id) }
        }

        mutating func usedPi(_ name: String?, _ arguments: Any?) {
            if name == "edit", let patch = (arguments as? [String: Any])?["input"] as? String {
                // oh-my-pi's default edit mode puts the paths in the hashline patch, not in a path argument.
                for file in ConversationTurns.files(ofPatch: patch) { note(file, in: &edited) }
            } else {
                used(name, arguments)
            }
        }

        /// Counts one tool call: Claude Code's Read/Grep/Glob/Edit/Write/Bash, or Codex's shell, exec_command,
        /// apply_patch and exec. A plan or a to-do list doesn't count as work done.
        mutating func used(_ name: String?, _ sent: Any?) {
            guard let name = name?.lowercased() else { return }
            if name.hasPrefix("mcp__claude-artifacts__"), let slug = (sent as? [String: Any])?["slug"] as? String {
                return note(slug, in: &artifacts)
            }
            let args = sent as? [String: Any]
            func path() -> String? { (args?["file_path"] ?? args?["notebook_path"] ?? args?["path"]) as? String }
            switch name {
            case "read": note(path(), in: &read)
            case "grep", "glob", "find": patterns += 1
            case "edit", "write", "multiedit", "notebookedit": note(path(), in: &edited)
            case "apply_patch", "exec":
                // Codex's code mode runs its tools from a script (`exec`). A patch in the script names the files it
                // edits, and a script without a patch counts as a command.
                let script = sent as? String ?? args?["input"] as? String ?? args?["patch"] as? String ?? ""
                let files = script.matches(of: ConversationTurns.scriptFile.regex)
                for file in files { note(String(file.1), in: &edited) }
                if files.isEmpty, name == "exec" { commands += 1 }
            case "bash", "shell", "shell_command", "exec_command", "local_shell": commands += 1
            case "todowrite", "update_plan", "todo", "wait": break
            default: others += 1
            }
        }

        private func note(_ path: String?, in list: inout [String]) {
            if let path, !path.isEmpty, !list.contains(path) { list.append(path) }
        }

        /// The run as one line, such as "Searched for 2 patterns, read 4 files" or "Edited Queue.swift,
        /// SyncTests.swift". It is nil when nothing was done.
        var line: String? {
            func count(_ number: Int, _ one: String, _ many: String) -> String? {
                number == 0 ? nil : "\(number) \(number == 1 ? one : many)"
            }
            func names(_ files: [String]) -> String {
                files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            }
            var parts = [
                count(patterns, "pattern", "patterns").map { "searched for " + $0 },
                count(read.count, "file", "files").map { "read " + $0 },
                count(edited.count, "file", "files").map { "edited " + $0 },
                count(commands, "command", "commands").map { "ran " + $0 },
                count(artifacts.count, "artifact", "artifacts").map { "used " + $0 },
                count(others, "tool", "tools").map { "used " + $0 },
                wanted.isEmpty ? nil : "wants to edit " + names(wanted)
            ].compactMap { $0 }
            // When a few files changed and nothing else happened, their names say more than their number.
            if parts.count == 1, (1...3).contains(edited.count) {
                parts = ["edited " + names(edited)]
            }
            guard let first = parts.first else { return nil }
            return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
        }
    }
}
