import Core
import Foundation

/// Pi's and oh-my-pi's messages. Their tools do what Claude Code's do, so they take its names, by which a step, an
/// artifact page and a map tell what a call did.
/// Limit: a file holds every branch of a conversation gone back in (/tree), and all of them are read.
extension WorkLog {
    static let tools = [
        "read": "Read", "edit": "Edit", "write": "Write", "bash": "Bash", "grep": "Grep", "glob": "Glob",
        "find": "Glob",
        "web_search": "WebSearch", "web_extract": "WebFetch", "task": "Task"
    ]

    mutating func pi(_ message: [String: Any], at: Date) {
        let content = message["content"]
        switch message["role"] as? String {
        case "user" where message["synthetic"] as? Bool != true:
            if let text = JSONL.promptText(content) { note(prompt: text, at: at) }
        case "assistant":
            for block in content as? [[String: Any]] ?? [] where block["type"] as? String == "toolCall" {
                guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                let args = block["arguments"] as? [String: Any] ?? [:]
                var call = Call(id: id, tool: Self.tools[name] ?? name, at: at, cwd: args["cwd"] as? String ?? cwd)
                call.path = args["path"] as? String
                call.command = args["command"] as? String
                call.url = args["url"] as? String
                call.pattern = args["pattern"] as? String
                call.query = args["query"] as? String
                call.task = (args["title"] ?? args["context"]) as? String
                if name == "edit", let patch = args["input"] as? String {
                    // oh-my-pi names the files in its patch.
                    let files = ConversationTurns.files(ofPatch: patch)
                    if files.count == 1 {
                        call.path = files[0]
                    } else {
                        call.patch = files.map { "*** Update File: " + $0 }.joined(separator: "\n")
                    }
                }
                if name == "task" { call.helpers = Self.piHelpers(args, of: call) }
                if name == "write" { call.fresh = fresh(args) }
                add(call)
            }
        case "toolResult":
            guard let id = message["toolCallId"] as? String else { return }
            defer { piHelpers(message, of: id, at: at) }
            change(id) { call in
                call.done = at
                call.pictures = Self.pictures(content)
                call.failed = message["isError"] as? Bool == true
                call.notRun = (message["notRun"] as? String).flatMap(NotRun.init) ?? Self.ohMyPisNo(message)
                let lines = Self.piDiff(message)
                for line in lines {
                    if line.hasPrefix("+") { call.added += 1 } else if line.hasPrefix("-") { call.removed += 1 }
                }
                // OpenCode says "Created file" of a new one, and this of one that was there.
                let wasThere = JSONL.texts(content).first?.hasPrefix("Wrote file") == true
                if lines.isEmpty, !call.failed, !wasThere { call.added = call.fresh ?? 0 }
            }
        default: break
        }
    }

    /// How many lines the file a call writes whole has, if it looks new. Pi, oh-my-pi and OpenCode don't say what
    /// changed in one.
    /// Limit: one that was there counts as new when the chat did nothing with it before.
    private func fresh(_ args: [String: Any]) -> Int? {
        guard let path = args["path"] as? String, let text = args["content"] as? String,
            !calls.contains(where: { $0.path.map { path.hasSuffix($0) || $0.hasSuffix(path) } == true })
        else { return nil }
        return ChatLines.lines(text).count
    }

    /// oh-my-pi says a no only in words, which came from its terminal or, from Kelp, by way of an extension.
    /// Limit: who asks before Pi's calls is an extension, and it words its no as it likes.
    private static func ohMyPisNo(_ message: [String: Any]) -> NotRun? {
        guard message["isError"] as? Bool == true, let tool = message["toolName"] as? String else { return nil }
        let no = ["user", "extension"].map { "Tool call denied by \($0): \(tool)" }
        return JSONL.texts(message["content"]).first.map(no.contains) == true ? .denied : nil
    }

    // "+ 121 text" (pi) or "+121|text" (oh-my-pi)
    private static let numbered = HeldRegex(/^([ +-])\s*\d+[ |](.*)$/)

    /// The lines an edit changed, without their numbers, from its result.
    static func piDiff(_ message: [String: Any]) -> [String] {
        let diff = (message["details"] as? [String: Any])?["diff"] as? String ?? ""
        return diff.split(separator: "\n").map { unnumbered(String($0)) }
    }
    static func unnumbered(_ line: String) -> String {
        line.wholeMatch(of: numbered.regex).map { String($0.1 + $0.2) } ?? line
    }
}
