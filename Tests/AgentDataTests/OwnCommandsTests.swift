import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData

/// Makes files in a project and, those with "~/", in its user's home. One without an ending is a skill's folder.
private func made(_ files: [(path: String, text: String)]) throws -> (cwd: String, env: [String: String]) {
    let root = tmp()
    for (path, text) in files {
        var file = root.appendingPathComponent(path.hasPrefix("~/") ? "home" + path.dropFirst() : "project/" + path)
        if file.pathExtension.isEmpty { file.append(path: "SKILL.md") }
        try Paths.ensure(file.deletingLastPathComponent())
        try Data(text.utf8).write(to: file)
    }
    return (root.path + "/project", ["HOME": root.path + "/home"])
}

/// Each agent reads its own folders, and takes one of two with one name. `inside`: it takes a skill in the middle of a
/// message too.
@Test(
    arguments: [
        (
            "antigravity", inside: false,
            [
                ".agents/workflows/ship.md", "~/.gemini/config/workflows/ship.md", "~/.agents/skills/tidy",
                ".agents/skills/tidy"
            ], ["ship .agents/workflows/ship.md", "tidy .agents/skills/tidy"]
        ),
        (
            "codex", true,
            ["~/.codex/prompts/ship.md", "~/.codex/skills/.system/draw", "~/.codex/skills/tidy", ".agents/skills/tidy"],
            ["$tidy .agents/skills/tidy", "$draw ~/.codex/skills/.system/draw"]
        ),
        (
            "copilot", true,
            [
                ".claude/commands/ship.md", ".claude/commands/team/ship.md", "~/.claude/commands/bake.md",
                "~/.copilot/skills/tidy", ".github/skills/tidy"
            ], ["ship .claude/commands/ship.md", "tidy .github/skills/tidy"]
        ),
        (
            "cursor", true,
            [".cursor/commands/ship.md", "~/.cursor/commands/ship.md", ".cursor/skills/tidy", "~/.claude/skills/tidy"],
            ["ship ~/.cursor/commands/ship.md", "tidy ~/.claude/skills/tidy"]
        ),
        (
            "droid", true,
            ["~/.factory/commands/ship.md", ".factory/commands/ship.md", "~/.agent/skills/tidy", ".claude/skills/bake"],
            ["ship .factory/commands/ship.md", "tidy ~/.agent/skills/tidy"]
        ),
        (
            "fx", true, ["~/.agents/skills/tidy", ".claude/skills/bake", ".fx/skills/ship", "~/.fx/skills/draw"],
            ["$draw ~/.fx/skills/draw", "$ship .fx/skills/ship", "$tidy ~/.agents/skills/tidy"]
        ),
        (
            "grok", false,
            [".claude/commands/ship.md", ".grok/commands/ship.md", "~/.cursor/skills/tidy", "~/.grok/skills/tidy"],
            ["ship .grok/commands/ship.md", "tidy ~/.grok/skills/tidy"]
        ),
        // Those of a project it takes only from the folders named in its settings.
        (
            "hermes", false,
            ["~/.hermes/skills/tidy", "~/.hermes/skills/work/ship", "~/.hermes/skills/a/b/bake", ".hermes/skills/draw"],
            ["tidy ~/.hermes/skills/tidy", "ship ~/.hermes/skills/work/ship"]
        ),
        (
            "kilo", false,
            [
                ".kilo/commands/ship.md", "~/.kilo/command/ship.md", ".kilo/command/team/ship.md",
                ".kilocode/workflows/bake.md", ".claude/skills/tidy"
            ],
            [
                "ship ~/.kilo/command/ship.md", "team/ship .kilo/command/team/ship.md",
                "bake .kilocode/workflows/bake.md", "tidy .claude/skills/tidy"
            ]
        ),
        (
            "muse", false,
            ["~/.config/muse/skills/tidy", ".claude/skills/tidy", ".agents/skills/work/ship", "~/.claude/skills/bake"],
            ["tidy .claude/skills/tidy", "bake ~/.claude/skills/bake"]
        ),
        (
            "omp", true,
            [
                ".claude/commands/team/ship.md", ".omp/commands/ship.md", "~/.claude/commands/bake.md",
                "~/.omp/agent/skills/tidy"
            ],
            [
                "ship .omp/commands/ship.md", "team:ship .claude/commands/team/ship.md",
                "skill:tidy ~/.omp/agent/skills/tidy"
            ]
        ),
        (
            "opencode", false,
            [
                ".opencode/command/team/ship.md", ".opencode/command/ship-all.md", ".opencode/command/ship.md",
                "~/.config/opencode/commands/bake.md", ".agents/skills/tidy"
            ],
            [
                "ship .opencode/command/ship.md", "ship-all .opencode/command/ship-all.md",
                "team/ship .opencode/command/team/ship.md", "bake ~/.config/opencode/commands/bake.md"
            ]
        ),
        (
            "pi", false, ["~/.pi/agent/prompts/ship.md", ".pi/prompts/ship.md", "~/.agents/skills/tidy"],
            ["ship .pi/prompts/ship.md", "skill:tidy ~/.agents/skills/tidy"]
        ),
        (
            "qwen", false, ["~/.qwen/commands/git/commit.md", ".qwen/commands/ship.toml", "~/.qwen/skills/tidy"],
            [
                "ship .qwen/commands/ship.toml", "git:commit ~/.qwen/commands/git/commit.md",
                "tidy ~/.qwen/skills/tidy"
            ]
        ),
        ("claude", false, [".claude/commands/ship.md"], [])   // says its own itself
    ] as [(String, inside: Bool, [String], [String])])
func anAgentsOwnCommandsAreRead(agent: String, inside: Bool, files: [String], found: [String]) throws {
    let (cwd, env) = try made(
        files.map { ($0, $0.hasSuffix("toml") ? "description = \"\($0)\"" : "---\ndescription: \($0)\n---\n") })
    let commands = OwnCommands.of(agent, cwd: cwd, env: env)
    #expect(commands.map { $0.name + " " + $0.about } == found)
    #expect(commands.allSatisfy { ($0.anywhere == true) == ($0.skill && inside) })
}

/// What a file says of its command: a description, or else its first words, and what can follow it, or that something
/// can.
@Test(
    arguments: [
        (
            "commands/ship.md", "---\ndescription: 'Ships it'\nargument-hint: <version>\n---\nShip $1",
            .init(name: "ship", about: "Ships it", hint: "<version>")
        ),
        (
            "commands/ship.md", "\n# Ship it\n\nShip $ARGUMENTS",
            .init(name: "ship", about: "Ship it", hint: "[arguments]")
        ),
        (
            "commands/ship.toml", "description = \"Ships it\"\nprompt = \"Ship {{args}}\"",
            .init(name: "ship", about: "Ships it", hint: "[arguments]")
        ),
        ("commands/ship.md", "", .init(name: "ship", about: "")), ("commands/ship it.md", "Ship", nil),
        ("commands/ship.txt", "Ship", nil),
        (
            "skills/tidy",
            "---\nname: tidy-up\ndescription: >-\n  Tidies\n  all up\nargument-hint: \"[folder]\"\n---\n",
            .init(name: "tidy-up", about: "Tidies all up", skill: true, hint: "[folder]")
        ),
        ("skills/tidy", "Tidy", .init(name: "tidy", about: "", skill: true)),
        ("skills/tidy", "---\nuser-invocable: false\n---\n", nil),
        ("skills/tidy", "---\ndisable-slash-command: true\n---\n", nil),
        ("skills/tidy", "---\nenvironments:\n  - kanban\n---\n", nil)
    ] as [(String, String, SessionOffers.Command?)])
func whatACommandsFileSaysIsRead(path: String, text: String, command: SessionOffers.Command?) throws {
    let (cwd, env) = try made([(".qwen/" + path, text)])
    #expect(OwnCommands.of("qwen", cwd: cwd, env: env) == [command].compactMap(\.self))
}

/// A variable or an account moves an agent's own folder, and a folder of skills can be a link to another agent's.
@Test func movedAndLinkedFoldersAreRead() throws {
    let (cwd, env) = try made([("~/moved/skills/tidy", ""), ("f.txt", "")]), moved = (env["HOME"] ?? "") + "/moved"
    func names(_ env: [String: String]) -> [String] { OwnCommands.of("copilot", cwd: cwd, env: env).map(\.name) }
    #expect(names(env).isEmpty)
    #expect(names(env.merging(["COPILOT_HOME": moved]) { $1 }) == ["tidy"])
    try FileManager.default.createDirectory(atPath: cwd + "/.github", withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: cwd + "/.github/skills", withDestinationPath: moved + "/skills")
    #expect(names(env) == ["tidy"])
}
