import Agents
import Core
import KelpKit

/// What the chat does itself about slash commands.
extension ChatModel {
    /// Whether the menu of model and effort can open now.
    var canChoose: Bool { canTune && !tuning && !busy && (setup?.model ?? setup?.effort) != nil }

    /// What the agent offers, if it said so already.
    var offered: SessionOffers.Offers? {
        canTune ? app.part { ChatOffers() }.byPlace[place] ?? beginning?.offers : nil
    }

    /// The commands and skills the agent takes, as far as they're known: as Claude Code said them, or another agent's
    /// own and those last read from the folders of the user and the project.
    var takes: [SessionOffers.Command] {
        isClaude
            ? offered?.commands ?? []
            : AgentCommands.all(of: session?.agent, with: app.part { ChatOffers() }.own[place] ?? [])
    }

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
                return tune(.init(id: id, model: model.id))
            }
        case .effort:
            if (setup?.runs(in: models) ?? models.first)?.efforts.contains(value) == true {
                return tune(.init(id: id, effort: value))
            }
        }
        menu = choice
    }

    enum Choice: Int { case model, effort }
    struct Misspelt: Equatable { var text: String, name: String, meant: String }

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
        guard text.hasSuffix(" "), let (name, rest) = ClaudeCommands.parse(text, known: takes.map(\.name)),
            rest.isEmpty, text.count == name.count + 2
        else { return "" }
        return takes.first { $0.name == name || $0.aliases?.contains(name) == true }?.hint ?? ""
    }

    private static func skill(_ about: String) -> String {
        let skill = String(localized: "Skill")
        return about.isEmpty ? skill : skill + " · " + about
    }

    /// One that needs nothing after it runs as it's chosen, and so do Claude Code's that open a menu or a screen.
    private func row(_ command: SessionOffers.Command) -> ChatPick.Row {
        let name = command.name, here = isClaude && ClaudeCommands.choices.contains(name)
        let screen = isClaude && !command.skill && ClaudeCommands.opensScreen(name) && !here
        let typed = name.hasPrefix("$") ? name : "/" + name
        return .init(
            title: typed,
            note: screen
                ? String(localized: "Opens in Terminal")
                : command.skill ? Self.skill(command.about) : command.about,
            insert: typed + " ", runs: screen || here || command.hint == nil)
    }

    /// The slash commands and skills of the agent, as the list over the field shows them, or only those it takes in the
    /// middle of a message too. What the user and the project have is read each time: the agent writes some as it goes.
    func commands(anywhere: Bool = false) async -> [ChatPick.Row] {
        if isBot {
            let clear = String(localized: "Start a new chat, in OpenBot too")
            return session?.isBotChat == true && !anywhere
                ? [.init(title: "/clear", note: clear, insert: "/clear ", runs: true)] : []
        }
        if isClaude {
            guard canTune, !anywhere else { return [] }
            let all = await offers().commands
            let screens = ClaudeCommands.screens.filter { name in !all.contains { $0.name == name } }
            return (all + screens.map { .init(name: $0, about: "") }).map(row)
        }
        // What was read before stays when the next letter ends this reading.
        let asked = beginning == nil ? id : beginning?.isNear == true ? beginning?.like?.id : nil
        if let asked, let own = await app.quiet(SessionOwnCommands(id: asked)) {
            app.part { ChatOffers() }.own[place] = own
        }
        return takes.filter { !anywhere || $0.anywhere == true }.map(row)
    }

    /// The user's message in a command, which the chat shows as any other: what the plan is to be about.
    func message(of command: String) -> String? {
        guard let (name, rest) = ClaudeCommands.parse(command), name == "plan", !rest.isEmpty,
            AgentCommands.known(to: session?.agent).contains(where: { $0.name == name })
        else { return nil }
        return rest
    }

    /// Shows the terminal for a slash command only it can show: at once for one known to open a screen, and else when
    /// nothing came of it: no turn, no question with its answers, no line in the chat after `last`, the chat's last as
    /// the command was sent.
    /// Not under a message being typed, the rest of which would go to the terminal.
    /// Limit: told by the time gone by, longer for Claude Code, whose own screens are known.
    func followCommand(_ text: String, after last: String?, wait: Duration? = nil) async {
        let agent = session?.agent ?? "", claude = isClaude, command = ClaudeCommands.parse(text)
        // Not its own of a name that the user's runs under.
        let own = claude ? nil : AgentCommands.known(to: agent).first { $0.name == command?.name && takes.contains($0) }
        if let command, command.rest.isEmpty,
            claude ? ClaudeCommands.opensScreen(command.name) : own?.hint?.hasPrefix("<") == true
        {
            return showTerminal(false)
        }
        // The page is empty after /clear, and that is all. The commands Kelp lists for the others have no screen, but
        // Qwen Code's /init asks first where there is a QWEN.md.
        let stays = claude ? ["clear"] : takes.map(\.name)
        if let command, stays.contains(command.name), (agent, command.name) != ("qwen", "init") { return }
        // Of another conversation most agents tell nothing before something is said there. Its page is empty till then.
        if let command, command.rest.isEmpty, AgentManifest.beginsAnew("/" + command.name, in: agent) {
            guard !working, let conversation else { return }
            left = last
            return show(conversation)
        }
        guard await passed(wait ?? (claude ? .seconds(5) : .seconds(2))) else { return }
        // One that ended the agent (/exit) has had its answer: the chat stays, over the bar that starts it again.
        if !working, !waitsForAnswer, session?.status != .exited, turns.last?.id == last, draft.isEmpty {
            showTerminal(false)
        }
    }
}
