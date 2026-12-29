import Core
import Foundation

/// The commands and skills that the user, a project and Kelp keep for an agent, read from the folders its own program
/// reads them from. Which folders those are was tried on each program in 2026-12, but for Cursor, Droid and
/// Antigravity, whose documentation and files say so.
/// Limit: plugins' own aren't here, nor those in folders above the chat's or in ones the agent's settings add.
public enum OwnCommands {
    /// Where an agent looks. Of two with one name it takes the first.
    struct Places {
        /// In the project, in the home folder ("~/") or in the agent's own ("=/"), which a variable or an account
        /// moves. A "/" or ":" at the end is what joins the folders in it to a command's name ("/team/review"): without
        /// one, the agent doesn't look into them.
        var commands: [String] = []
        /// A "/" at the end is for skills that lie a folder deeper too, by their kind.
        var skills: [String] = []
        /// What a skill's name follows: a word after the slash ("skill:"), or Codex's "$" in its place.
        var sign = ""
        /// Whether a skill counts anywhere in a message.
        var anywhere = false
    }

    static let places: [String: Places] = [
        Session.codexAgent: .init(
            skills: [".agents/skills", ".codex/skills", "~/.agents/skills", "=/skills", "=/skills/.system"],
            sign: "$", anywhere: true),
        "antigravity": .init(
            commands: [
                ".agents/workflows", "~/.gemini/config/global_workflows", "~/.gemini/config/workflows"
            ],
            skills: ["=/skills", ".agents/skills", ".agent/skills", "~/.gemini/config/skills", "~/.agents/skills"]),
        "copilot": .init(
            commands: [".claude/commands"],
            skills: [".github/skills", ".agents/skills", ".claude/skills", "=/skills", "~/.agents/skills"],
            anywhere: true),
        "cursor": .init(
            commands: ["=/commands", "~/.claude/commands", ".cursor/commands", ".claude/commands"],
            skills: ["~/", ""].flatMap { root in
                [".cursor", ".claude", ".codex", ".grok", ".agents"].map { root + $0 + "/skills" }
            }, anywhere: true),
        "droid": .init(
            commands: [".factory/commands", "=/commands"],
            skills: [
                ".factory/skills", ".agents/skills", ".agent/skills", "=/skills", "~/.agents/skills", "~/.agent/skills"
            ], anywhere: true),
        "fx": .init(   // Limit: of two with one name it takes neither
            skills: ["=/skills", ".fx/skills", ".agents/skills", "~/.agents/skills"], sign: "$", anywhere: true),
        "grok": .init(
            commands: [
                ".grok/commands", ".agents/commands", ".claude/commands", ".cursor/commands", "=/commands",
                "~/.agents/commands", "~/.claude/commands", "~/.cursor/commands"
            ],
            skills: [
                ".grok/skills", ".agents/skills", ".claude/skills", ".cursor/skills", "=/skills", "~/.agents/skills",
                "~/.claude/skills", "~/.cursor/skills"
            ]),
        "hermes": .init(skills: ["=/skills/"]),
        "kilo": .init(
            commands: ["~/.kilo", "~/.kilocode", ".kilo", ".kilocode", "~/.config/kilo"].flatMap {
                [$0 + "/commands/", $0 + "/command/"]
            } + [".kilo", ".kilocode", "~/.kilo", "~/.kilocode"].map { $0 + "/workflows" },
            skills: ["~/.kilo", "~/.kilocode", ".kilo", ".kilocode", "~/.config/kilo"].flatMap {
                [$0 + "/skills", $0 + "/skill"]
            } + [".agents/skills", ".claude/skills", "~/.agents/skills", "~/.claude/skills"]),
        "muse": .init(
            skills: [
                ".agents/skills", ".codex/skills", ".claude/skills", "~/.config/muse/skills", "~/.agents/skills",
                "~/.claude/skills"
            ]),
        "omp": .init(
            commands: [
                ".omp/commands", "=/commands", ".claude/commands:", ".agent/commands", ".agents/commands",
                "~/.agent/commands", "~/.agents/commands", ".opencode/commands"
            ],
            skills: [
                ".omp/skills", "=/skills", ".claude/skills", ".agent/skills", ".agents/skills", "~/.agent/skills",
                "~/.agents/skills", ".codex/skills", ".opencode/skills"
            ], sign: "skill:", anywhere: true),
        "opencode": .init(
            commands: [".opencode", "~/.config/opencode"].flatMap { [$0 + "/commands/", $0 + "/command/"] }),
        "pi": .init(
            commands: [".pi/prompts", "=/prompts"],
            skills: [".pi/skills", ".agents/skills", "=/skills", "~/.agents/skills"], sign: "skill:"),
        "qwen": .init(
            commands: [".qwen/commands:", "=/commands:"],
            skills: [".qwen/skills", ".agents/skills", "=/skills", "~/.agents/skills"])
    ]

    /// Those of `agent` in a chat in the folder `cwd`, which runs with `env`.
    public static func of(_ agent: String, cwd: String, env: [String: String]) -> [SessionOffers.Command] {
        guard let places = places[agent] else { return [] }
        let home = env["HOME"] ?? NSHomeDirectory(), own = AgentHome.dir(agent, env: env, home: home)?.path ?? home
        func folder(_ place: String) -> URL {
            let root = place.hasPrefix("~/") ? home : place.hasPrefix("=/") ? own : cwd
            let inside = place.trimmingPrefix(/[~=]\//).trimmingCharacters(in: [":"])
            // A folder that is a link is listed only by its own name.
            return URL(fileURLWithPath: root).appendingPathComponent(inside).resolvingSymlinksInPath()
        }
        let commands = places.commands.flatMap { place in
            files(in: folder(place), joint: place.last.flatMap { "/:".contains($0) ? String($0) : nil })
        }
        func inside(_ folder: URL) -> [URL] { FileManager.default.items(in: folder).sorted { $0.path < $1.path } }
        let skills = places.skills.flatMap { place in
            let all = inside(folder(place))
            return (all + (place.hasSuffix("/") ? all.flatMap(inside) : [])).compactMap { skill($0, places) }
        }
        var seen: Set<String> = []
        return (commands + skills).filter { !$0.name.contains(where: \.isWhitespace) && seen.insert($0.name).inserted }
    }

    /// The commands kept as files in `folder`, by the file's name. Qwen Code takes one written in TOML too.
    private static func files(in folder: URL, joint: String?) -> [SessionOffers.Command] {
        let all = FileManager.default
        let names = joint == nil ? all.names(in: folder.path) : all.subpaths(atPath: folder.path) ?? []
        // By the name without its ending: "deploy" stands before "deploy-all".
        return names.map { (path: $0, name: ($0 as NSString).deletingPathExtension) }.sorted {
            ($0.name, $0.path) < ($1.name, $1.path)
        }.compactMap { path, name in
            let toml = path.hasSuffix(".toml")
            guard toml || path.hasSuffix(".md"),
                let text = String(contentsIfAny: folder.appendingPathComponent(path))
            else { return nil }
            return command(name.replacingOccurrences(of: "/", with: joint ?? "/"), text, toml: toml)
        }
    }

    private static func command(_ name: String, _ text: String, toml: Bool) -> SessionOffers.Command {
        let head = toml ? [:] : AddonFiles.frontmatter(text)
        let about = toml ? MiniTOML(text).string("description") : head["description"] ?? AddonFiles.opening(text)
        // One whose text has a place for words waits for them, though it doesn't say what they are.
        let takes = text.contains(/\$ARGUMENTS|\$@|\$[1-9]|\{\{args\}\}/) ? "[arguments]" : nil
        return .init(name: name, about: about ?? "", skill: false, hint: head["argument-hint"] ?? takes)
    }

    private static func skill(_ folder: URL, _ places: Places) -> SessionOffers.Command? {
        guard let text = String(contentsIfAny: folder.appendingPathComponent("SKILL.md")) else { return nil }
        let head = AddonFiles.frontmatter(text)
        // Hermes has one for a board of its own, and leaves it out elsewhere.
        guard head["user-invocable"] != "false", head["disable-slash-command"] != "true", head["environments"] == nil
        else { return nil }
        return .init(
            name: places.sign + (head["name"] ?? folder.lastPathComponent), about: head["description"] ?? "",
            skill: true, hint: head["argument-hint"], anywhere: places.anywhere ? true : nil)
    }
}
