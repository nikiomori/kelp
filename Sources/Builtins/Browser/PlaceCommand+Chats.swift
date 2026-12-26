// The chats on the one line (`PlaceCommand`): those that are open, the one in use, which the words typed can go to, and
// a new one that starts with them.
import Core
import KelpKit

/// An open chat, as a row names it.
struct ListedChat: Hashable {
    let id: String, title: String, agent: String, project: String

    /// Those with any of the words typed in their names, the ones with the most first. Words as short as "to" count
    /// only while there are no others.
    static func matching(_ typed: String, _ chats: [Self]) -> [Self] {
        let all = typed.lowercased().split(separator: " "), long = all.filter { $0.count > 2 }
        let words = long.isEmpty ? all : long
        let found = chats.map { chat in (chat, words.filter { chat.title.lowercased().contains($0) }.count) }
        return found.filter { $0.1 > 0 }.enumerated()
            .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map(\.element.0)
    }
}

extension BrowserPlace {
    var openChats: [ListedChat] { AskChoices.open(app).map(listed) }
    private func listed(_ chat: Session) -> ListedChat {
        ListedChat(
            id: chat.id, title: app.catalog.displayName(chat), agent: chat.agent ?? "",
            project: app.projectName(app.worktree(chat.worktreeId)?.repoId) ?? "")
    }

    /// Who can be given the words as a task: the chat in use, and a new one in the project on screen. A chat that asks
    /// something can't, because the words would be typed into its question.
    func tasks(_ words: String) -> [AddressSuggestions.Row] {
        var rows: [AddressSuggestions.Row] = []
        let inUse = app.workbench.agentInFront?.id
        if !words.isEmpty, let chat = AskChoices.open(app).first(where: { $0.id == inUse }), chat.status != .waiting {
            rows.append(.tell(listed(chat), words))
        }
        let repo = app.worktree(app.workbench.workspaceId)?.repoId ?? app.repos.first?.id
        if !app.catalog.installed.isEmpty, let repo, let name = app.projectName(repo) {
            rows.append(.start(repo: repo, name: name, words))
        }
        return rows
    }

    /// The words go to the chat as a message, and it comes in sight.
    func tell(_ chat: ListedChat, _ words: String) {
        app.workbench.focus(session: chat.id)
        Task { _ = await app.call(SessionSend(id: chat.id, text: words, enter: true)) }
    }
}
