import Agents
import Core
import Testing

private func preset(_ id: String) throws -> AgentManifest {
    try #require(AgentManifest.presets.first { $0.id == id })
}

/// An agent typed into a terminal is a chat when its command opens one; what prints and ends, or runs a subcommand, stays
/// a terminal's command.
@Test(arguments: [
    ("claude", "", true), ("claude", "--model opus", true), ("claude", "Fix the bug", true), ("claude", "-c", true),
    ("claude", "--resume abc", true), ("claude", "-- -p", true),
    ("claude", "-p hi", false), ("claude", "--model opus --print", false), ("claude", "--output-format=x -p", false),
    ("claude", "--version", false), ("claude", "mcp list", false), ("claude", "--verbose mcp list", false),
    ("claude", "update", false),
    ("codex", "", true), ("codex", "-p work", true), ("codex", "resume --last", true), ("codex", "exec hi", false),
    ("pi", "", true), ("pi", "--mode json", false), ("pi", "install npm:x", false), ("opencode", ".", true),
    ("opencode", "serve", false), ("muse", "", true), ("muse", "resume --last", true), ("muse", "usage", false)
])
func aTypedCommandOpensAChat(agent: String, line: String, chat: Bool) throws {
    #expect(try preset(agent).opensChat(line.split(separator: " ").map(String.init)) == chat)
}

private let typedLines: [(String, [String], [String], [String])] = [
    (
        "claude", ["--model", "opus"], ["--session-id", "ID", "--model", "opus"],
        ["--model", "opus", "--session-id", "ID"]
    ),
    ("claude", ["fix it"], ["--session-id", "ID", "fix it"], ["--session-id", "ID"]),
    ("claude", ["--verbose", "fix it"], ["--session-id", "ID", "--verbose", "fix it"], ["--session-id", "ID"]),
    (
        "claude", ["--model=opus", "go"], ["--session-id", "ID", "--model=opus", "go"],
        ["--model=opus", "--session-id", "ID"]
    ),
    ("claude", ["--", "-c"], ["--session-id", "ID", "--", "-c"], ["--session-id", "ID"]),
    // A conversation named by the user: the hooks say which it is, under the id that waits for them.
    ("claude", ["-c", "--model", "opus"], ["-c", "--model", "opus"], ["--model", "opus", "--session-id", "ID"]),
    ("claude", ["--resume", "login bug"], ["--resume", "login bug"], ["--session-id", "ID"]),
    (
        "claude", ["--resume=0B5E7C11-5B0C-4D39-8D0F-6A1F0C1D2E3F"], ["--resume=0B5E7C11-5B0C-4D39-8D0F-6A1F0C1D2E3F"],
        ["--session-id", "0B5E7C11-5B0C-4D39-8D0F-6A1F0C1D2E3F"]
    ),
    // Pi has no hooks to say it, so the one named is kept, or a wake takes the folder's latest.
    ("pi", ["hello there"], ["--session-id", "ID", "hello there"], ["--session-id", "ID"]),
    ("pi", ["--session", "a.jsonl"], ["--session", "a.jsonl"], ["--session", "a.jsonl"]),
    ("pi", ["-c"], ["-c"], []),
    // Codex pins nothing; its -c is a setting.
    ("codex", ["-c", "model=x", "fix it"], ["-c", "model=x", "fix it"], ["-c", "model=x"]),
    ("codex", ["resume", "--last"], ["resume", "--last"], ["resume", "--last"])
]

/// What was typed runs as it was typed, a new conversation pinned to an id. What brings the chat back later is its
/// options without the prompt, which would be sent again, and its conversation.
@Test(arguments: typedLines)
func aTypedLineRunsAsTypedAndComesBackWithoutItsPrompt(
    agent: String, args: [String], run: [String], again: [String]
) throws {
    let line = try preset(agent).typed(args, id: "ID")
    #expect(line.run == run && line.again == again)
}
