import Core
import KelpKit

/// What the chat does itself about slash commands.
extension ChatModel {
    /// Whether the menu of model and effort can open now.
    var canChoose: Bool { canTune && !tuning && !busy && (setup?.model ?? setup?.effort) != nil }

    /// What the agent offers, if it said so already.
    private var offered: SessionOffers.Offers? { canTune ? app.part { ChatOffers() }.byPlace[place] : nil }

    /// Does what is typed itself instead of sending it, when it can: /model and /effort choose for this chat here.
    /// Typed in Claude Code's terminal they change every new one, so it never gets them. True when it did.
    func answersHere(_ text: String) -> Bool {
        guard canChoose || canTune && isClaude, let (name, rest) = ClaudeCommands.parse(text),
            let choice: Choice = name == "model" ? .model : name == "effort" ? .effort : nil
        else { return false }
        if offered == nil, !rest.isEmpty {
            Task {
                _ = await offers()
                choose(choice, rest.lowercased())
            }
        } else {
            choose(choice, rest.lowercased())
        }
        return true
    }

    /// Changes to `value`, or opens the menu when it's none of what the agent offers.
    private func choose(_ choice: Choice, _ value: String) {
        let models = offered?.models ?? []
        switch choice {
        case .model:
            if let model = models.first(where: { [$0.id, $0.name.lowercased()].contains(value) }) {
                return tune(.init(id: id, model: model.id), model.name)
            }
        case .effort:
            if (setup?.runs(in: models) ?? models.first)?.efforts.contains(value) == true {
                return tune(.init(id: id, effort: value), ChatSetupLine.effort(value))
            }
        }
        menu = choice
    }

    /// Stops a command that doesn't exist once, so it can be put right. True when it did.
    func catches(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard misspelt?.text != text, let offered, let name = ClaudeCommands.parse(text)?.name else { return false }
        let known = offered.commands.flatMap { [$0.name] + ($0.aliases ?? []) }
        guard !known.isEmpty, let meant = ClaudeCommands.meant(by: name, offered: known) else { return false }
        misspelt = .init(text: text, name: name, meant: meant)
        return true
    }

    /// What can follow the command typed, shown after it in grey until something does ("[name]").
    func hint(after text: String) -> String {
        guard text.hasSuffix(" "), let (name, rest) = ClaudeCommands.parse(text), rest.isEmpty,
            text.count == name.count + 2
        else { return "" }
        return offered?.commands.first { $0.name == name || $0.aliases?.contains(name) == true }?.hint ?? ""
    }

    private static func skill(_ about: String) -> String {
        let skill = String(localized: "Skill")
        return about.isEmpty ? skill : skill + " · " + about
    }

    /// One that needs nothing after it runs as it's chosen, and so do those that open a menu or a screen.
    private func row(_ command: SessionOffers.Command) -> ChatPick.Row {
        let name = command.name, here = ClaudeCommands.choices.contains(name)
        let screen = !command.skill && ClaudeCommands.opensScreen(name) && !here
        return .init(
            title: "/" + name,
            note: screen
                ? String(localized: "Opens in Terminal")
                : command.skill ? Self.skill(command.about) : command.about,
            insert: "/\(name) ", runs: screen || here || command.hint == nil)
    }

    /// The slash commands and skills of the agent, as the list over the field shows them.
    func commands() async -> [ChatPick.Row] {
        if isBot {
            let clear = String(localized: "Start a new chat, in OpenBot too")
            return session?.isBotChat == true
                ? [.init(title: "/clear", note: clear, insert: "/clear ", runs: true)] : []
        }
        if isClaude, canTune {
            let all = await offers().commands
            let screens = ClaudeCommands.screens.filter { name in !all.contains { $0.name == name } }
            return (all + screens.map { .init(name: $0, about: "") }).map(row)
        }
        guard let agent = session?.agent, Self.known[agent] != nil, let workspace = session?.worktreeId else {
            return []
        }
        let addons = await app.quiet(AddonsList(worktreeId: workspace, session: id))?.items ?? []
        return Self.commands(of: agent, addons)
    }

    static func commands(of agent: String, _ addons: [Addon]) -> [ChatPick.Row] {
        guard let known = known[agent] else { return [] }
        let own = known.commands.map { ChatPick.Row(title: "/" + $0.name, note: $0.about, insert: "/\($0.name) ") }
        guard let sign = known.skill else { return own }
        let skills = addons.filter { $0.kind == .skill && !$0.off && $0.agents.contains(agent) }
        return own
            + skills.map { .init(title: sign + $0.name, note: skill($0.about ?? ""), insert: sign + $0.name + " ") }
    }

    /// What an agent that doesn't list its commands takes: what a skill's name follows (nil: it takes none by name),
    /// and its own commands that work in the chat, with no screen to choose on.
    private static let known: [String: (skill: String?, commands: [(name: String, about: String)])] = {
        let compact = String(localized: "Shorten the conversation to free room")
        let agents = String(localized: "Write an AGENTS.md for this project")
        let plan = String(localized: "Make a plan before anything changes")
        return [
            Session.codexAgent: ("$", [("compact", compact), ("init", agents), ("plan", plan)]),
            "copilot": (
                "/", [("compact", compact), ("init", String(localized: "Write instructions for this project"))]
            ),
            "cursor": ("/", [("summarize", compact)]),
            "droid": (nil, [("compact", compact)]),
            "grok": ("/", [("compact", compact), ("plan", plan)]),
            "kilo": (nil, [("compact", compact)]),
            "opencode": (nil, [("compact", compact), ("init", agents)]),
            "pi": ("/skill:", [("compact", compact)]),
            "qwen": ("/", [("compress", compact), ("init", String(localized: "Write a QWEN.md for this project"))])
        ]
    }()

    /// The user's message in a command, which the chat shows as any other: what the plan is to be about.
    func message(of command: String) -> String? {
        guard let (name, rest) = ClaudeCommands.parse(command), name == "plan", !rest.isEmpty,
            Self.known[session?.agent ?? ""]?.commands.contains(where: { $0.name == name }) == true
        else { return nil }
        return rest
    }

    /// Shows the terminal for a slash command only it can show: at once for one known to open a screen, and else when
    /// nothing came of it, neither a turn nor a line in the chat after `last`, the chat's last as the command was sent.
    /// Not under a message being typed, the rest of which would go to the terminal.
    /// Limit: told by the time gone by, longer for Claude Code, whose own screens are known.
    func followCommand(_ text: String, after last: String?, wait: Duration? = nil) async {
        let claude = session?.agent == Session.claudeAgent, command = ClaudeCommands.parse(text)
        if claude, let command, command.rest.isEmpty, ClaudeCommands.opensScreen(command.name) {
            return showTerminal()
        }
        // The page is empty after /clear, and that is all. The commands Kelp lists have no screen, but Qwen Code's
        // /init asks first where there is a QWEN.md.
        let agent = session?.agent ?? "", stays = claude ? ["clear"] : Self.known[agent]?.commands.map(\.name) ?? []
        if let command, stays.contains(command.name), (agent, command.name) != ("qwen", "init") { return }
        guard await passed(wait ?? (claude ? .seconds(5) : .seconds(2))) else { return }
        if !working, turns.last?.id == last, draft.isEmpty {
            showTerminal()
        }
    }
}
