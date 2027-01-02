import AppKit
import Core
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// What the lists of the chat's field find for what is typed: commands, skills, files, and issues.

@Test(
    arguments: [
        ("/", 1, ChatPick.Kind.command, "", 0), ("/comp", 5, .command, "comp", 0), ("/comp", 3, .command, "co", 0),
        ("/team/re", 8, .command, "team/re", 0), ("Now /ti", 7, .skill, "ti", 4), ("Use $ti", 7, .skill, "$ti", 4),
        ("see @Sou", 8, .file, "Sou", 4), ("a\n@b/c", 6, .file, "b/c", 2), ("@", 1, .file, "", 0),
        ("Fix #21", 7, .item, "21", 4), ("#", 1, .item, "", 0)
    ] as [(String, Int, ChatPick.Kind, String, Int)])
func theWordAtTheCaretOpensAList(text: String, caret: Int, kind: ChatPick.Kind, query: String, start: Int) {
    let range = NSRange(location: start, length: caret - start)
    #expect(ChatPick.at(caret, in: text) == ChatPick(kind: kind, query: query, range: range))
}

@Test(arguments: [
    ("", 0), ("In /Users/me", 12), ("me@home", 7), ("/comp now", 9), ("@a ", 3), ("@a", 9), ("C#", 2), ("5$", 2),
    ("# Title", 7)
])
func otherWordsOpenNone(text: String, caret: Int) { #expect(ChatPick.at(caret, in: text) == nil) }

@Test(arguments: [
    ("co", ["/compact-all", "/compact", "/context", "/ponytail:compare"]),
    ("compact", ["/compact", "/compact-all"]), ("TEXT", ["/context"]), ("zz", []),
    ("", ["/ponytail:compare", "/compact-all", "/compact", "/context", "/notify", "/team/tidy", "$tidy"]),
    // "/team/" is a folder's commands and "/Users/me" none. "$" is a part of Codex's names, which "/" finds too.
    ("team/", ["/team/tidy"]), ("Users/me", []), ("ti", ["$tidy", "/team/tidy", "/notify"]), ("$ti", ["$tidy"])
])
func theNearestCommandComesFirst(query: String, found: [String]) {
    let all = ["/ponytail:compare", "/compact-all", "/compact", "/context", "/notify", "/team/tidy", "$tidy"].map {
        ChatPick.Row(title: $0, note: "", insert: $0 + " ")
    }
    #expect(ChatPick.commands(all, query).map(\.title) == found)
}

/// An agent that doesn't say its commands offers those of its own that work in the chat, and after them the user's. Of
/// two with one name, the one that runs is there: OpenCode, Kilo and Qwen Code let the user's take the place of theirs.
@Test(
    arguments: [
        ("antigravity", "compact", false), ("codex", "review", false), ("copilot", "plan", false),
        ("crush", "init", false), ("cursor", "commit", false), ("droid", "compress", false), ("fx", "compact", false),
        ("grok", "goal", false), ("hermes", "plan", false), ("kilo", "review", true), ("muse", "init", false),
        ("omp", "commit", false), ("opencode", "init", true), ("pi", "compact", false), ("qwen", "commit", true)
    ])
func anAgentsCommandsAreListedOnce(agent: String, both: String, isUsers: Bool) {
    let users = [SessionOffers.Command(name: both, about: "Mine"), .init(name: "ship", about: "Mine")]
    let all = AgentCommands.all(of: agent, with: users), own = AgentCommands.known(to: agent)
    #expect(all.count == own.count + 1 && Set(all.map(\.name)).count == all.count)
    #expect(all.last?.name == "ship" && all.first { $0.name == both }.map { $0.about == "Mine" } == isUsers)
    #expect(!own.contains { $0.about.isEmpty })
}

@Test func theBestFileComesFirst() {
    let paths = ["docs/changes.md", "Sources/Chat/ChatFoot.swift", "Sources/My Files/chat.txt"]
    let rows = ChatPick.files(paths, paths.map(ProjectFiles.FuzzyPath.init), "chat.txt", to: "claude")
    let best = ChatPick.Row(
        title: "chat.txt", note: "Sources/My Files", insert: "@\"Sources/My Files/chat.txt\" ", section: .files)
    #expect(rows.first == best)
    let plain = ChatPick.files(paths, paths.map(ProjectFiles.FuzzyPath.init), "chatfoot", to: "codex")
    #expect(plain.map(\.insert) == ["Sources/Chat/ChatFoot.swift "])
}
