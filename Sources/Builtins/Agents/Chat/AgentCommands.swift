import Core

/// The slash commands that an agent has itself and that do their work in the chat, for the agents that don't say theirs
/// (`SessionOffers`). Those that open a screen in its terminal, or only print there, aren't here.
/// Limit: by hand, of the versions of 2026-12. One that isn't here can be typed all the same; one that Codex doesn't
/// know stays in its terminal's field, and is to be taken out there.
enum AgentCommands {
    /// Each with what can follow it, in the agent's own words. One in "<>" has to: without it, only the terminal shows
    /// what comes of the command.
    private static let known: [String: [String]] = [
        "antigravity": ["compact [message]", "plan [task]", "goal <objective>", "learn [instruction]"],
        Session.codexAgent: ["compact", "init", "plan [prompt]", "review <instructions>", "goal <objective>"],
        "copilot": [
            "compact [focus]", "init", "plan [prompt]", "review [prompt]", "security-review [prompt]",
            "research <topic>"
        ],
        "crush": ["init"],
        "cursor": ["summarize", "plan [prompt]", "commit", "goal <objective>"],
        "droid": ["compress [prompt]"],
        "fx": ["compact"],
        "grok": ["compact", "plan [description]", "goal <objective>", "deep-research <query>"],
        "hermes": [
            "compress [focus topic]", "init [notes]", "plan [task]", "goal <text>", "learn [what to learn from]"
        ],
        "kilo": ["compact", "init", "review [uncommitted|branch|commit|pr]", "goal <objective>"],
        "muse": ["compact [focus]", "init", "goal <objective>", "deep-research <question>"],
        "omp": ["compact [instructions]", "init", "plan [prompt]", "goal <objective>", "commit [instructions]"],
        "opencode": ["compact", "init", "review [commit|branch|pr]", "goal <objective>"],
        "pi": ["compact [instructions]"],
        "qwen": ["compress", "init", "plan [task]", "goal <objective>", "remember <text>", "commit"]
    ]

    /// What agents call those of theirs that aren't here, one agent or another. Typed whole, such a name is never taken
    /// for a longer one that begins with it ("/review" for a skill "review-pr").
    private static let unlisted = Set(
        """
        agent agents apps artifact changelog clear config context cost dashboard debug diff droids exit export \
        extensions fork help hooks hotkeys keymap login logout mcp mcps memories memory missions model models name new \
        permissions plugin plugins quit redo rename resume review rewind rule schedule session session-info sessions \
        settings share skill skills stats status summary tasks theme themes timeline todo tools tree undo usage \
        variants workspaces
        """.split(separator: " "))
    static func isUnlisted(_ name: String) -> Bool { unlisted.contains(name[...]) || ClaudeCommands.isOwn(name) }

    static func known(to agent: String?) -> [SessionOffers.Command] {
        guard let agent else { return [] }
        return (known[agent] ?? []).map { line in
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            return .init(name: parts[0], about: about(parts[0], agent), hint: parts.count > 1 ? parts[1] : nil)
        }
    }

    /// Those and the `users`' own. Of two with one name, the one that runs: the user's in these three, the agent's in
    /// the others.
    static func all(of agent: String?, with users: [SessionOffers.Command]) -> [SessionOffers.Command] {
        let known = known(to: agent), theirs = ["kilo", "opencode", "qwen"].contains(agent)
        func without(_ all: [SessionOffers.Command], _ others: [SessionOffers.Command]) -> [SessionOffers.Command] {
            let names = Set(others.map(\.name))
            return all.filter { !names.contains($0.name) }
        }
        return theirs ? without(known, users) + users : known + without(users, known)
    }

    private static func about(_ name: String, _ agent: String) -> String {
        switch (name, agent) {
        case ("commit", _): String(localized: "Commit the changes")
        case ("goal", _): String(localized: "Work on until a goal is met")
        case ("init", "copilot"): String(localized: "Write instructions for this project")
        case ("init", "qwen"): String(localized: "Write a QWEN.md for this project")
        case ("init", _): String(localized: "Write an AGENTS.md for this project")
        case ("learn", _), ("remember", _): String(localized: "Keep something for later chats")
        case ("plan", _): String(localized: "Make a plan before anything changes")
        case ("research", _), ("deep-research", _): String(localized: "Look into a question in depth")
        case ("review", _): String(localized: "Look over the changes")
        case ("security-review", _): String(localized: "Look for security holes in the changes")
        default: String(localized: "Shorten the conversation to free room")
        }
    }
}
