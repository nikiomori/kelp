import Core
import KelpKit

/// How a chat goes on that has more in it than its model reads: "continue" would fail the same way.
enum WayOn: Equatable {
    /// The agent's own command keeps a summary of the chat, and then the message goes again.
    case shorten(String)
    /// The agent has no such command.
    case newChat

    var title: String {
        switch self {
        case .shorten: String(localized: "Shorten and Send Again")
        case .newChat: String(localized: "Send in a New Chat")
        }
    }
    var about: String {
        switch self {
        case .shorten: String(localized: "Shortening keeps a summary of it. Then your message goes again.")
        case .newChat: String(localized: "A new chat starts with your message.")
        }
    }
}

extension ChatModel {
    /// nil when the turn ended for another `reason`.
    func wayOn(after reason: String) -> WayOn? {
        guard ProviderError.isTooLong(reason), !isBot, lastAsked != nil else { return nil }
        let names = isClaude ? ["compact"] : AgentCommands.known(to: session?.agent).map(\.name)
        return names.first(where: Self.shortens.contains).map { .shorten("/" + $0) } ?? .newChat
    }

    private static let shortens = ["compact", "compress", "summarize"]
    /// The message that goes again: not the command to shorten the chat, which may have failed the same way.
    private var lastAsked: Turn? {
        prompts.last { ClaudeCommands.parse($0.text).map { Self.shortens.contains($0.name) } != true }
    }

    var grownTooLong: String {
        let name = setup?.model.map(UsageReportView.model) ?? app.catalog.name(session?.agent)
        return String(localized: "This chat has grown longer than \(name) can read.")
    }

    /// Sends the last message again: into this chat once it is shortened, held over the field till then, or into a new
    /// one.
    func goOn(_ way: WayOn) async {
        guard !goesOn, let turn = lastAsked else { return }
        goesOn = true
        defer { goesOn = false }
        guard let (draft, rest) = await typed(turn), let text = await written(draft) else { return }
        let message = [text, rest].compactMap(\.self).joined(separator: "\n\n")
        switch way {
        case .newChat:
            app.workbench.starter?.newAgent(
                session?.agent, prompt: message, pasted: pasted(in: message, of: draft), split: .right)
        case .shorten(let command):
            // When that came to nothing before, the message may be left to the user: no turn's end would send it.
            let isLeft = session?.next?.prefix(session?.nextHeld ?? 0).contains(message) == true
            if isLeft { guard await takeBack(message) else { return } }
            // Held first, as the agent may be done before the next call, and once.
            if isLeft || session?.next?.contains(message) != true {
                let next = SessionNext(id: id, add: message, pasted: pasted(in: message, of: draft))
                guard await app.call(next) != nil else { return }
            }
            if !(await send(command)) { await takeBack(message) }
        }
    }
}
