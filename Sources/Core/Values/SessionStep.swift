import Foundation

/// What an agent's tool does now, read from the PreToolUse hook that starts it. A working agent's row says it as its
/// second line, such as "Editing callback.ts" or "Reading 3 files".
public struct SessionStep: Codable, Sendable, Equatable {
    public enum Doing: String, Codable, Sendable, CaseIterable {
        case running, editing, writing, reading, searching
    }

    public var doing: Doing
    /// What the tool acts on: a command, a file's name, a pattern, or a site.
    public var what: String
    /// How many files, when the tool acts on more than one: several Reads in a row, or a patch to several files.
    public var files: Int?

    public init(_ doing: Doing, _ what: String, files: Int? = nil) {
        self.doing = doing
        self.what = what
        self.files = files
    }

    /// Reads the step from a PreToolUse hook's payload: Claude Code's tools, Droid's (Execute, Create, FetchUrl), and
    /// Codex's (Bash, apply_patch). nil for any other tool or event, where the row says "Working".
    public init?(hook payload: JSONValue) {
        guard payload["hook_event_name"]?.string == "PreToolUse" else { return nil }
        let input = payload["tool_input"]
        func text(_ key: String) -> String? {
            let line = input?[key]?.string?.split(whereSeparator: \.isNewline).first
            return line.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        func file(_ key: String) -> String? { text(key).map { ($0 as NSString).lastPathComponent } }
        let step: SessionStep? =
            switch payload["tool_name"]?.string {
            case "Bash", "Execute":
                input?["command"]?.string.map(AgentCommand.short).flatMap { $0.isEmpty ? nil : .init(.running, $0) }
            case "Edit", "MultiEdit": file("file_path").map { .init(.editing, $0) }
            case "NotebookEdit": file("notebook_path").map { .init(.editing, $0) }
            case "Write", "Create": file("file_path").map { .init(.writing, $0) }
            case "Read": file("file_path").map { .init(.reading, $0) }
            case "WebFetch", "FetchUrl": text("url").map { .init(.reading, URL(string: $0)?.host ?? $0) }
            case "Grep", "Glob": text("pattern").map { .init(.searching, $0) }
            case "WebSearch": text("query").map { .init(.searching, $0) }
            case "apply_patch": Self.patched(input?["command"]?.string ?? input?["input"]?.string ?? "")
            default: nil
            }
        guard let step else { return nil }
        self = step
    }

    /// The same for a call known by its tool and what it was given, as a conversation's step is.
    public init?(tool: String, detail: String) {
        let given = ["command", "file_path", "notebook_path", "url", "pattern", "query"].map {
            ($0, JSONValue.string(detail))
        }
        self.init(
            hook: .object([
                "hook_event_name": .string("PreToolUse"), "tool_name": .string(tool),
                "tool_input": .object(Dictionary(uniqueKeysWithValues: given))
            ]))
    }

    /// The files a Codex patch changes ("*** Update File: src/a.ts"), as one step.
    private static func patched(_ patch: String) -> SessionStep? {
        var names: [String] = []
        for match in patch.matches(of: /\*\*\* (?:Add|Update|Delete) File: (.+)/) {
            let name = (String(match.1).trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent
            if !names.contains(name) { names.append(name) }
        }
        return names.first.map { .init(.editing, $0, files: names.count > 1 ? names.count : nil) }
    }
}
