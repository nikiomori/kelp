import Core
import Foundation
import os

/// Reads what an agent keeps of a subagent beside its parent's conversation. Claude Code's is
/// `<conversation>/subagents/agent-<id>.jsonl`, and a `.meta.json` with the subagent's kind and task; Qwen Code's is in
/// a folder of its own (`QwenChat.helper`), oh-my-pi's `<conversation>/<id>.jsonl`, Muse's
/// `subagent/<id>/session.jsonl`, and Grok's and fx's a chat among the others. That of OpenCode, Kilo, Crush and
/// Hermes is a chat of its own in the same database, and Codex's one in a file of its own (`CodexHelpers`).
/// Thinking and what tools printed are left out, because the steps and the final report say enough.
public enum SubagentTranscript {
    /// Returns the subagent's transcript, found from the parent's transcript or from a sibling subagent's transcript,
    /// because a hook sent from inside a subagent names that subagent. The id comes from a tab's URI, so nothing in it
    /// may lead out of the folder.
    public static func file(parent: URL, id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        if QwenChat.reads(parent) { return QwenChat.helper(id, of: parent) }
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let folder = parent.deletingLastPathComponent()
        let subagents =
            folder.lastPathComponent == "subagents"
            ? folder : parent.deletingPathExtension().appendingPathComponent("subagents")
        return subagents.appendingPathComponent("agent-\(id).jsonl")
    }

    /// The same for Grok, Muse, fx and oh-my-pi, whose subagents are named ("QueueReader", "QueueReader.Tests").
    public static func helperFile(parent: URL, id: String) -> URL? {
        if UsageFormat.grok.reads(parent) {
            // One with a folder of its own to work in has its chat with that folder's.
            let chats = parent.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            return UUID(uuidString: id).flatMap { PiHistory.grokFile(id: $0.uuidString, root: chats) }
        }
        if parent.lastPathComponent == MuseChat.file { return MuseChat.helper(id, of: parent) }
        if parent.lastPathComponent == FxChat.file { return FxChat.helper(id, of: parent) }
        if parent.lastPathComponent == HermesChat.file { return HermesChat.url(id, in: parent) }
        guard id.first?.isLetter == true,
            id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) })
        else { return nil }
        return parent.deletingPathExtension().appendingPathComponent(id + ".jsonl")
    }

    /// Their subagents of `parent` whose files changed since `date`, by id.
    public static func helperFiles(parent: URL, since date: Date) -> [String: URL] {
        if parent.lastPathComponent == HermesChat.file {
            return HermesChat.atWork(parent, since: date).reduce(into: [:]) { files, one in
                files[one.key] = HermesChat.url(one.key, in: parent)
            }
        }
        let own = parent.deletingLastPathComponent(), isFx = parent.lastPathComponent == FxChat.file
        let folder =
            switch parent.lastPathComponent {
            case MuseChat.file: own.appendingPathComponent(MuseChat.helpers)
            case FxChat.file: own.deletingLastPathComponent()
            default: parent.deletingPathExtension()
            }
        let names = Logger.kelp("chat").attempt("listing a chat's agents") { () -> [String] in
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: folder.path)
        }
        let files = (names ?? []).compactMap { name -> (String, URL)? in
            let id = name.hasSuffix(".jsonl") ? String(name.dropLast(6)) : name
            guard let file = helperFile(parent: parent, id: id), FileManager.default.fileExists(atPath: file.path)
            else { return nil }
            let values = Logger.kelp("chat").attempt("reading an agent's time") {
                try file.resourceValues(forKeys: [.contentModificationDateKey])
            }
            guard let changed = values?.contentModificationDate, changed > date,
                !isFx || FxChat.began(file)?.parent == own.lastPathComponent
            else { return nil }
            return (id, file)
        }
        return Dictionary(files) { first, _ in first }
    }

    /// Returns the last tool the subagent called, read from the end of its transcript.
    public static func lastStep(_ url: URL) -> SubagentStep? {
        let tail = ChatLines.read(url, count: 262_144, slim: true)?.data ?? Data()
        if UsageFormat.codex.reads(url) {
            var log = WorkLog()
            log.read(codexOwn(tail))
            return log.calls.last.map(step)
        }
        for line in JSONL.lines(tail).reversed() {
            if let step = assistant(line)?.steps.last { return step }
        }
        return nil
    }

    /// What the subagent whose transcript is `url` was started for.
    public static func task(_ url: URL) -> String? {
        UsageFormat.codex.reads(url) ? codexTask(url) : meta(of: url)?["description"] as? String
    }

    private static func meta(of url: URL) -> [String: Any]? {
        FileManager.default.contents(atPath: url.deletingPathExtension().appendingPathExtension("meta.json").path)
            .flatMap(JSONL.object)
    }

    /// The whole transcript as pi's lines, for an agent that keeps other ones. nil for the rest.
    private static func rewritten(_ url: URL) -> Data? {
        guard !ChatLines.plain(url) else { return nil }
        return url.fragment != nil && ![CrushChat.file, HermesChat.file].contains(url.lastPathComponent)
            ? OpenCodeChat.whole(url) : ChatLines.read(url, count: ChatTail.most, slim: true)?.data
    }

    /// Reads the whole transcript. The file is memory-mapped, not read, because a long transcript runs to tens of
    /// megabytes, and most of its lines are skipped without being parsed.
    public static func journal(_ url: URL) throws -> SessionSubagentJournal.Journal {
        if UsageFormat.codex.reads(url) { return try codexJournal(url) }
        let data = try rewritten(url) ?? Data(contentsOf: url, options: .mappedIfSafe)
        let meta = meta(of: url)
        var journal = SessionSubagentJournal.Journal(
            kind: meta?["agentType"] as? String ?? "", task: meta?["description"] as? String)
        var lastText: String?
        for line in JSONL.lines(data) {
            if journal.told == nil || journal.kind.isEmpty { opening(line, into: &journal) }
            guard let reply = assistant(line) else { continue }
            journal.steps += reply.steps
            journal.model = reply.model ?? journal.model
            journal.context = reply.context ?? journal.context
            journal.report = reply.report ?? journal.report
            lastText = reply.text ?? lastText
        }
        journal.report = journal.report ?? lastText
        journal.task = journal.task ?? WorkLog.firstLine(journal.told)   // Grok's says no more
        return journal
    }

    /// What it was started with, from the lines a transcript begins with.
    private static func opening(_ line: Data, into journal: inout SessionSubagentJournal.Journal) {
        guard journal.steps.isEmpty, journal.told == nil, let entry = JSONL.object(line) else { return }
        if entry["type"] as? String == "session_init" {
            journal.kind = entry["agent"] as? String ?? journal.kind
            journal.task = journal.task ?? WorkLog.firstLine((entry["task"] as? String).map(own))
        }
        let message = entry["message"] as? [String: Any], content = message?["content"]
        guard message?["role"] as? String == "user" else { return }
        let told =
            content as? String
            ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n\n")
        journal.told = told.map(own)
    }

    /// A task without the line oh-my-pi puts over each.
    private static func own(_ task: String) -> String {
        let line = "Complete assignment thoroughly:\n\n"
        return task.hasPrefix(line) ? String(task.dropFirst(line.count)) : task
    }

    private struct Assistant {
        var steps: [SubagentStep] = [], model: String?, context: Int?, report: String?, text: String?
    }

    private static let marker = Data(#""assistant""#.utf8)

    private static func assistant(_ line: Data) -> Assistant? {
        guard line.range(of: marker) != nil, let object = JSONL.object(line),
            let message = object["message"] as? [String: Any],
            object["type"] as? String == "assistant" || message["role"] as? String == "assistant",
            let content = message["content"] as? [[String: Any]]
        else { return nil }
        var reply = Assistant(model: message["model"] as? String)
        if let usage = message["usage"] as? [String: Any] {
            reply.context = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].reduce(0) {
                $0 + (usage[$1] as? Int ?? 0)
            }
            if let total = usage["totalTokens"] as? Int { reply.context = total }   // oh-my-pi
        }
        let at = JSONL.date(object["timestamp"]) ?? .distantPast
        for block in content {
            if block["type"] as? String == "text", let text = block["text"] as? String { reply.text = text }
            guard ["tool_use", "toolCall"].contains(block["type"] as? String), let name = block["name"] as? String
            else { continue }
            let input = (block["input"] ?? block["arguments"]) as? [String: Any] ?? [:]
            let tool = block["type"] as? String == "toolCall" ? WorkLog.tools[name] ?? name : name
            if tool == "SubagentHandback" {
                reply.report = input["message"] as? String
                continue
            }
            if name == "yield" { continue }   // how an oh-my-pi agent hands back what it was asked for
            reply.steps.append(SubagentStep(tool: tool, detail: detail(input, cwd: object["cwd"] as? String), at: at))
        }
        return reply
    }

    /// Returns the one detail that says what a call did: its path, the command's first line, or what it looked for.
    private static func detail(_ input: [String: Any], cwd: String?) -> String {
        let value =
            ["file_path", "path", "command", "pattern", "url", "query", "description", "prompt"].lazy.compactMap {
                input[$0] as? String
            }.first ?? ""
        let line = value.split(separator: "\n").first.map(String.init) ?? ""
        return cwd.map { line.replacingOccurrences(of: $0 + "/", with: "") } ?? line
    }
}
