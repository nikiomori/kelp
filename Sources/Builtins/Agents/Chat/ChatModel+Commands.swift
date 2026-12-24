import Core
import KelpKit

/// What the chat does itself about slash commands.
extension ChatModel {
    /// Whether the menu of model and effort can open now.
    var canChoose: Bool {
        let setup = conversation?.setup
        return canTune && !tuning && !working && session?.status != .waiting && (setup?.model ?? setup?.effort) != nil
    }

    /// What the agent offers, if it said so already.
    private var offered: SessionOffers.Offers? { canTune ? app.part { ChatOffers() }.byPlace[place] : nil }

    /// Does what is typed itself instead of sending it, when it can: /model and /effort choose for this chat here, as
    /// typed in the terminal they change every new one. True when it did.
    func answersHere(_ text: String) -> Bool {
        guard canChoose, let (name, rest) = ClaudeCommands.parse(text),
            let choice: Choice = name == "model" ? .model : name == "effort" ? .effort : nil
        else { return false }
        let models = offered?.models ?? [], value = rest.lowercased()
        let now = models.first { $0.name == conversation?.setup?.model.map(UsageReportView.model) } ?? models.first
        switch choice {
        case .model:
            if let model = models.first(where: { [$0.id, $0.name.lowercased()].contains(value) }) {
                tune(.init(id: id, model: model.id))
                return true
            }
        case .effort:
            if now?.efforts.contains(value) == true {
                tune(.init(id: id, effort: value))
                return true
            }
        }
        menu = choice
        return true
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
        let name = command.name, here = ClaudeCommands.choices.contains(name) && canChoose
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
        if canTune {
            let all = await offers().commands
            let screens = ClaudeCommands.screens.filter { name in !all.contains { $0.name == name } }
            return (all + screens.map { .init(name: $0, about: "") }).map(row)
        }
        guard session?.agent == Session.codexAgent, let workspace = session?.worktreeId else { return [] }
        let own = [
            ("compact", String(localized: "Shorten the conversation to free room")),
            ("init", String(localized: "Write an AGENTS.md for this project"))
        ].map { ChatPick.Row(title: "/" + $0.0, note: $0.1, insert: "/\($0.0) ") }
        let addons = await app.quiet(AddonsList(worktreeId: workspace, session: id))?.items ?? []
        let skills = addons.filter { $0.kind == .skill && !$0.off && $0.agents.contains(Session.codexAgent) }
        return own
            + skills.map { .init(title: "$" + $0.name, note: Self.skill($0.about ?? ""), insert: "$\($0.name) ") }
    }

    /// Shows the terminal for a slash command only it can show: at once for one known to open a screen, and else when
    /// nothing came of it, neither a turn nor a line in the chat after `last`, the chat's last as the command was sent.
    /// Limit: told by the time gone by, longer for Claude Code, whose own screens are known.
    func followCommand(_ text: String, after last: String?, wait: Duration? = nil) async {
        let claude = session?.agent == Session.claudeAgent, command = ClaudeCommands.parse(text)
        if claude, let command, command.rest.isEmpty, ClaudeCommands.opensScreen(command.name) {
            return showTerminal()
        }
        guard !claude || command?.name != "clear" else { return }   // the page is empty after it, and that is all
        if await passed(wait ?? (claude ? .seconds(5) : .seconds(2))), !working, turns.last?.id == last {
            showTerminal()
        }
    }
}
