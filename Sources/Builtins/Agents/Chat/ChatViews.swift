import Core
import KelpKit

/// Which chats show as Kelp draws them, and which as the agent's own terminal. Each chat keeps the view it was last
/// shown in; one never shown opens in the view the user chose last, the terminal until they choose.
@MainActor
struct ChatViews {
    static let key = "chat.views", lastKey = "chat.view"
    let app: AppModel

    /// The agents whose conversations Kelp draws. Agents Overview's own agent has its screen already.
    static func draws(_ session: Session?) -> Bool {
        guard let session, session.role != .overview else { return false }
        return [Session.claudeAgent, Session.codexAgent].contains(session.agent)
    }

    func isChat(_ session: Session) -> Bool {
        guard Self.draws(session) else { return false }
        return app.uiState[Self.key]?[session.id]?.bool ?? app.uiState[Self.lastKey]?.bool ?? false
    }

    /// Keeps the view `id` is shown in, forgetting chats that are gone.
    func keep(_ id: String, chat: Bool) {
        var kept: [String: JSONValue] = [:]
        if case .object(let all)? = app.uiState[Self.key] { kept = all.filter { app.session($0.key) != nil } }
        kept[id] = .bool(chat)
        app.uiState[Self.key] = .object(kept)
    }

    func choose(_ id: String, chat: Bool) {
        keep(id, chat: chat)
        app.uiState[Self.lastKey] = .bool(chat)
    }
}
