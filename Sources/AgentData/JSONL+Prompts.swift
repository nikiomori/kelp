import Core
import Foundation

extension JSONL {
    // Made once: a literal is parsed again each time its line runs (`HeldRegex`).
    static let mediaMarker = HeldRegex(/<(\/?)(image|audio)(?: name=[^>]*)?>/)
    /// With the newlines Claude Code puts round it.
    static let pastedTag = HeldRegex(/\n{0,2}<pasted_content(?: [^>]*)?>\n?|\n?<\/pasted_content(?: [^>]*)?>\n?/)
    static let openingTag = HeldRegex(/<([\w-]+)(?=[>\s])/)
    static let commandName = HeldRegex(/<command-name>(.*?)<\/command-name>/)
    static let commandArgs = HeldRegex(/<command-args>([\s\S]*?)<\/command-args>/)
    private static let commandPrint = HeldRegex(
        /<local-command-std(?:out|err)>([\s\S]*)<\/local-command-std(?:out|err)>\s*/)
    private static let colors = HeldRegex(/\x{1B}\[[0-9;?]*[ -\/]*[@-~]/)

    private static let shellCommand = HeldRegex(/<bash-input>([\s\S]*)<\/bash-input>\s*/)
    private static let shellPrint = HeldRegex(
        /<bash-stdout>([\s\S]*)<\/bash-stdout>\s*<bash-stderr>([\s\S]*)<\/bash-stderr>\s*/)

    /// What a slash command of Claude Code's printed. nil when `text` is something else. After /compact it names a key
    /// of its terminal and Kelp's own hook, which nobody needs in the chat.
    static func printed(_ text: String) -> String? {
        text.wholeMatch(of: commandPrint.regex).map { plain($0.1).replacing(ofCompact.regex, with: "") }
    }
    private static let ofCompact = HeldRegex(
        /\ \(ctrl\+o to see full summary\)|\n\w+ \[kelp hook \w+\] completed successfully/)

    /// A command typed after ! in Claude Code's terminal, and what one printed, which its file has with <, > and &
    /// escaped.
    static func typedInShell(_ text: String) -> String? {
        text.wholeMatch(of: shellCommand.regex).map { $0.1.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    static func printedByShell(_ text: String) -> String? {
        text.wholeMatch(of: shellPrint.regex).map {
            let all = [plain($0.1), plain($0.2)].filter { !$0.isEmpty }.joined(separator: "\n")
            return [("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")].reduce(all) {
                $0.replacingOccurrences(of: $1.0, with: $1.1)
            }
        }
    }

    /// What a terminal shows, without its colours and the blank lines around it. The first line keeps its indent, which
    /// the columns of the lines below go by.
    static func plain(_ text: some StringProtocol) -> String {
        let text = String(text).replacing(colors.regex, with: "")
        let end = text.lastIndex { !$0.isWhitespace }.map(text.index(after:)) ?? text.startIndex
        return String(text[..<end].drop(while: \.isNewline))
    }

    /// The start of what /context tells the agent: how much is used, and by what.
    static func contextTable(_ text: String) -> String? {
        let parts = text.components(separatedBy: "\n### ")
        guard parts.count > 1, let used = parts[0].firstMatch(of: contextUsed.regex),
            let table = parts[1].range(of: "\n|")
        else { return nil }
        return "**\(used.1) of \(used.2) tokens used**\n\n"
            + parts[1][table.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static let contextUsed = HeldRegex(/\*\*Tokens:\*\* (\S+) \/ (\S+)/)

    /// What the user sent while the agent worked. Claude Code keeps no message of it, only that it gave it to the
    /// agent, as it does with other agents' messages and its own notes. What they said with a no ("Tell Claude what to
    /// change") stands beside the refused call.
    static func sentAmid(_ entry: [String: Any]) -> Any? {
        if let said = entry["userFeedback"] as? String, entry["isSidechain"] as? Bool != true {
            let beside = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return [["type": "text", "text": said]] + beside.filter { $0["type"] as? String == "image" }
        }
        guard let given = entry["attachment"] as? [String: Any], given["type"] as? String == "queued_command",
            given["commandMode"] as? String == "prompt", given["isMeta"] as? Bool != true,
            [nil, "human"].contains((given["origin"] as? [String: Any])?["kind"] as? String)
        else { return nil }
        return given["prompt"]
    }

    /// What Claude Code writes as an answer when there is none: when it opens a chat again whose last turn was cut off,
    /// and what a model says after it. Its terminal hides the line.
    static func isFiller(_ entry: [String: Any]) -> Bool {
        let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]]
        return content?.count == 1 && content?.first?["text"] as? String == "No response requested."
            && entry["type"] as? String == "assistant"
    }

    /// The first user text block supplies the session title and work-log prompt.
    static func promptText(_ content: Any?) -> String? {
        texts(content).lazy.compactMap(typed).first.map(TaskBrief.shown)
    }

    /// Whether Claude Code noted there, as a message of the user's, that they stopped it.
    static func isStop(_ content: Any?) -> Bool { texts(content).first?.hasPrefix(stopped) == true }
    private static let stopped = "[Request interrupted"

    /// Codex puts an opening and closing text block around an attachment. The same tags alone can be genuine HTML.
    static func texts(_ content: Any?) -> [String] {
        if let text = content as? String { return [text] }
        let items = content as? [[String: Any]] ?? []
        return items.indices.compactMap { i in
            guard let text = items[i]["text"] as? String else { return nil }
            if let marker = text.wholeMatch(of: Self.mediaMarker.regex) {
                let media = marker.1.isEmpty ? i + 1 : i - 1
                if items.indices.contains(media), items[media]["type"] as? String == "input_\(marker.2)" { return nil }
            }
            return text
        }
    }

    private static let generatedTags: Set<Substring> = [
        "environment_context", "user_instructions", "turn_aborted", "subagent_notification", "user_shell_command",
        "user_action", "skill", "codex_internal_context", "agent_message_board_notification", "image_resize_notice",
        "system-reminder", "task-notification", "teammate-message", "artifact-content-authored-by-others",
        "command-name", "command-message", "command-args", "local-command-caveat", "local-command-stdout",
        "local-command-stderr", "bash-input", "bash-stdout", "bash-stderr", "ide_opened_file", "ide_selection",
        "kelp-aside"   // how a question asked beside a chat is to be answered (`SessionAside`)
    ]

    /// The pictures that go with what Kelp tells an agent: as marks where the agent took them in, else as paths.
    private static let picturesOfKelp = HeldRegex(
        /(?S)^\s*(?:\[Image #?\d+\]\s*|@?(?:"\/[^"\n]+"|\/(?:\\.|[^\\\s])+)\s+)+(?=<kelp from=")/)
    /// `text` from Kelp's own message on, where only pictures stand before one.
    static func afterPictures(_ text: String) -> String { text.replacing(picturesOfKelp.regex, with: "") }

    /// Skips leading transcript wrappers. User text can follow a wrapper in the same block or start with markup itself.
    /// A paste is what the person sent: its `<pasted_content>` wrapper goes and its text stays.
    static func typed(_ raw: String) -> String? {
        let unwrapped = raw.replacing(Self.pastedTag.regex, with: "")
        var text = afterPictures(unwrapped).trimmingCharacters(in: .whitespacesAndNewlines)[...]
        while let tag = text.prefixMatch(of: Self.openingTag.regex),
            generatedTags.contains(tag.1) || text.hasPrefix("<kelp from=\"")
        {
            if tag.1.hasPrefix("command-"), let name = text.firstMatch(of: Self.commandName.regex)?.1,
                let args = text.firstMatch(of: Self.commandArgs.regex)?.1,
                !args.allSatisfy(\.isWhitespace)
            {
                return "\(name) \(args)"
            }
            guard let end = text.range(of: "</\(tag.1)>") else { return nil }
            text = text[end.upperBound...].drop(while: \.isWhitespace)
            if tag.1 == "task-notification", text.hasPrefix("Read the output file to retrieve the result:") {
                return nil
            }
        }
        guard !text.isEmpty, !text.hasPrefix("# AGENTS.md"), !text.hasPrefix(stopped) else { return nil }
        return String(text)
    }
}
