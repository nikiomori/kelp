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
        /// No turn begins with it: it was sent while the agent worked, or is a command Claude Code answers itself.
        public var amid = false
        /// The calls of a run of tools, where they were asked for, and what its line counts.
        public var steps: [SessionConversation.Step]?, deeds: [ChatDeed]?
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
        for (index, source) in reader.sources.enumerated() where source.amid { reader.turns[index].amid = true }
        if steps {
            let calls = calls(in: data)
            for (index, source) in reader.sources.enumerated() where reader.turns[index].role == .did {
                let made = source.calls.compactMap { calls[$0] }.map(step)
                reader.turns[index].steps = made.isEmpty ? nil : made
                reader.turns[index].deeds = source.deeds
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
        private var settled = Run(), plans = PlanFiles(), places = Places()
        /// What was asked and isn't answered yet, by the call, and the form that the next message answers.
        var asked: [String: [Asked]] = [:], closed: [SessionQuestion]?
        var goal = Goal()   // Codex's
        private(set) var at: String?   // the entry's being read
        private var before: String?   // of what came before it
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
            /// What the two lines count.
            var deeds: [ChatDeed]?, askingDeeds: [ChatDeed]?
            /// The user sent it while the agent worked; the agent said the turn is over with these words, or it was
            /// stopped there (false).
            var amid = false, over: Bool?
            /// What the agent's program said, when the turn is that and no run of tools.
            var note: ChatNotice?
        }

        /// Reads a Claude Code transcript entry, a pi/oh-my-pi session message, or a Codex response item.
        mutating func read(_ entry: [String: Any]) {
            if let place = places.back(with: entry) { leave(after: place) }
            let count = turns.count
            let payload = entry["payload"] as? [String: Any], at = entry["timestamp"] as? String
            defer {
                places.note(entry, before: count, turns: turns.count)
                // Codex tells of each thing in an event too, the moment before it writes it down.
                if entry["type"] as? String != "event_msg" { before = at }
            }
            self.at = at
            known = known || ["user", "assistant", "message", "response_item"].contains(entry["type"] as? String)
            hear(entry)
            if commands { note(entry) }
            if commands, readCommand(entry) { return }
            if let sent = JSONL.sentAmid(entry) { return say("user", sent, at: at, amid: true) }
            switch (entry["type"] as? String, payload?["type"] as? String) {
            case (let role?, _) where role == "user" || role == "assistant":
                // A subagent's lines, Claude Code's own notes and a compaction's summary are skipped, because no one
                // said them.
                guard entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true,
                    entry["isCompactSummary"] as? Bool != true, !JSONL.isFiller(entry)
                else { return }
                let message = entry["message"] as? [String: Any]
                if JSONL.isStop(message?["content"]) { return stop() }
                say(role, message?["content"], at: at)
                if Self.ends.contains(message?["stop_reason"] as? String) { end() }
            case ("message", _):
                if let message = entry["message"] as? [String: Any] { readPi(message, at: at) }
            case ("response_item", "message"?): say(payload?["role"] as? String, payload?["content"], at: at)
            case ("event_msg", "task_complete"?): end()
            case ("event_msg", "turn_aborted"?): stop()
            case ("event_msg", "item_completed"?): aside(payload?["item"])
            case ("compacted", _): shorten(to: payload?["message"] as? String)
            case ("response_item", "reasoning"?): think(JSONL.texts(payload?["summary"]).joined(separator: "\n\n"))
            case ("response_item", let kind?) where kind.hasSuffix("_call"):
                let raw = payload?["arguments"] ?? payload?["input"] ?? payload?["action"]
                let sent: Any? = (raw as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? raw
                let name = payload?["name"] as? String ?? (kind == "local_shell_call" ? "shell" : nil)
                if name.map(ConversationTurns.asides.contains) != true, !asks(name, sent, call: payload?["call_id"]) {
                    called(payload?["call_id"] ?? payload?["id"], at: at) { $0.used(name, sent) }
                }
            default: break
            }
            if let payload { noteGoal(payload) }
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
                    name != "rename" || !ForkPoints.copied(rest)
                {
                    command = line
                }
                return true
            }
            if let typed = JSONL.typedInShell(text) {
                known = true
                command = nil
                inShell(typed, printed: "")
                return true
            }
            if let printed = JSONL.printedByShell(text) {
                known = true
                add(printed, role: .agent, printed: .plain)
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

        /// A command the user typed after ! in the agent's terminal.
        private mutating func inShell(_ command: String, printed: String) {
            add("! " + command, role: .user, at: at)
            add(printed, role: .agent, printed: .plain)
        }

        private mutating func readPi(_ message: [String: Any], at: String?) {
            let content = message["content"]
            switch message["role"] as? String {
            case "bashExecution" where commands:
                guard let typed = message["command"] as? String else { return }
                inShell(typed, printed: JSONL.plain(message["output"] as? String ?? ""))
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
                    if !answersForm(text) { add(text, role: .user, at: at, pictures: WorkLog.pictures(items)) }
                }
            case "assistant":
                _ = answersForm("")   // no message came of it
                // Asked for again, it came after those requests failed; an error comes after what was said before it.
                let failed = message["stopReason"] as? String == "error"
                if commands, !failed { noteFailures(of: message) }
                for item in content as? [[String: Any]] ?? [] {
                    switch item["type"] as? String {
                    case "thinking": think(item["thinking"] as? String)
                    case "text":
                        if let raw = item["text"] as? String, let text = Self.said(raw) { add(text, role: .agent) }
                    case "toolCall":
                        let name = item["name"] as? String, sent = item["arguments"] as? [String: Any]
                        if let plan = plans.called(item["id"], name, sent) {
                            add(plan, role: .agent)
                        } else if !asks(name, sent, call: item["id"]) {
                            called(item["id"], at: at) { $0.usedPi(name, sent) }
                        }
                    default: break
                    }
                }
                if Self.ends.contains(message["stopReason"] as? String) { end() }
                if message["stopReason"] as? String == "aborted" { stop() }
                if commands, failed { noteFailures(of: message) }
            case "toolResult": plans.returned(message)
            default: break
            }
        }

        private mutating func say(_ role: String?, _ content: Any?, at: String?, amid: Bool = false) {
            guard role == "user" || role == "assistant" else { return }
            let items = content as? [[String: Any]] ?? []
            for item in items where item["type"] as? String == "thinking" { think(item["thinking"] as? String) }
            let texts = JSONL.texts(content)
            let text = texts.compactMap(role == "user" ? JSONL.typed : Self.said).joined(separator: "\n\n")
            let isCommand = texts.first?.hasPrefix("<command-name>") == true   // and begins no turn (`readCommand`)
            if isCommand, text.hasPrefix("/rename "), ForkPoints.copied(text) { return }   // Kelp's own
            add(
                text, role: role == "user" ? .user : .agent, at: role == "user" ? at : nil,
                pictures: role == "user" ? WorkLog.pictures(items) : 0, amid: amid)
            if isCommand, !text.isEmpty { turns[turns.count - 1].amid = true }
            for item in items where item["type"] as? String == "tool_use" {
                let name = item["name"] as? String
                if name == PlanAsk.tool, let plan = (item["input"] as? [String: Any])?["plan"] as? String {
                    add(plan, role: .agent)
                } else if !asks(name, item["input"], call: item["id"]) {
                    called(item["id"], at: at) { $0.used(name, item["input"]) }
                }
            }
        }

        private mutating func called(_ id: Any?, at: String?, _ use: (inout Run) -> Void) {
            var one = Run()
            use(&one)
            // Agents started are a run of their own, since their rows stay in sight.
            if run.line != nil, one.line != nil, (run.helpers > 0) != (one.helpers > 0) { endRun() }
            use(&run)
            run.note(call: id, at: at)
            if let id = id as? String, waiting.contains(id), !one.edited.isEmpty || one.commands > 0 {
                settled.wanted += one.edited.filter { !settled.wanted.contains($0) }
                settled.wantedCommands += one.commands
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

        mutating func add(
            _ text: String, role: Turn.Role, at: String? = nil, pictures: Int = 0,
            printed: SessionConversation.Turn.Printed? = nil, amid: Bool = false
        ) {
            guard !text.isEmpty || pictures > 0 else { return }
            endRun()
            if role == .agent, printed == nil, let last = turns.indices.last, turns[last].role == .agent,
                sources[last].printed == nil, sources[last].over == nil
            {
                turns[last].text += "\n\n" + text
                sources[last].ended = self.at
            } else {
                turns.append(Turn(role: role, text: text, at: at))
                sources.append(
                    Source(
                        at: self.at, ended: self.at, pictures: pictures, thought: role == .agent ? thought : nil,
                        printed: printed, amid: amid))
                thought = nil
            }
        }

        /// How a message ends that ends its turn, in Claude Code's file and in pi's.
        private static let ends: Set<String?> = ["end_turn", "max_tokens", "stop", "length"]

        /// The agent says its turn is over with what it said last. It may be woken later, by its background work.
        private mutating func end() {
            if run.calls.isEmpty, turns.last?.role == .agent { sources[sources.count - 1].over = true }
        }

        /// The person stopped the agent after what was said or done last.
        private mutating func stop() {
            endRun()
            if let last = sources.indices.last, sources[last].over == nil { sources[last].over = false }
        }

        /// Takes off what was said from the first message after `place` turns.
        private mutating func leave(after place: Int) {
            let left = turns.indices.dropFirst(place).first { turns[$0].role == .user && !sources[$0].amid }
            guard let left else { return }
            turns.removeSubrange(left...)
            sources.removeSubrange(left...)
            (run, settled, thought, command) = (Run(), Run(), nil, nil)
        }

        /// The tools used since the last words, as one line.
        mutating func endRun() {
            if let line = run.line {
                turns.append(Turn(role: .did, text: line))
                sources.append(
                    Source(
                        at: run.at, calls: run.calls, edited: run.edited, thought: thought,
                        asking: settled.asks ? settled.line : nil, deeds: run.deeds,
                        askingDeeds: settled.asks ? settled.deeds : nil))
                thought = nil
            }
            (run, settled) = (Run(), Run())
        }

        private static func said(_ raw: String) -> String? {
            // Codex writes its plan between tags, which its terminal leaves out.
            let text = ["<proposed_plan>", "</proposed_plan>"]
                .reduce(raw) { $0.replacingOccurrences(of: $1, with: "") }
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }
}
