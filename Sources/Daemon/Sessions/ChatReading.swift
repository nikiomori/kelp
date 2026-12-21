import AgentData
import Core
import Foundation

/// What reading a chat as text and giving it to another take (`session.conversation`, `session.give`): the records, the
/// agents' conversations, and of the sessions only what one printed and a change to a record.
struct ChatReading: Sendable {
    let store: Store, live: SessionTable, conversations: Conversations
    let printed: @Sendable (_ id: String, _ bytes: Int) throws -> String
    let edit:
        @Sendable (_ id: String, _ held: Bool, _ change: @escaping @Sendable (inout Session) -> Void) throws -> Void
}

extension SessionConversation: Handled {
    static let agents = AgentAccess.reads
    /// About what an agent's shell tool shows of one command.
    static let usual = 24 << 10

    func handle(_ chats: ChatReading) throws -> String {
        guard let stored = try chats.store.session(id) else { throw RPCError.noSession(id) }
        let live = chats.live[id], session = live?.snapshot ?? stored
        // Limit: `all` is what the phone gets, the last 256 KB of words in the file's last 4 MB.
        let turns = chats.conversations.phoneConversation(of: session, live: live).turns
        guard !turns.isEmpty else {
            return "“\(session.displayTitle)”: the end of its terminal, as Kelp can't read this conversation.\n\n"
                + (try chats.printed(id, Self.usual))
        }
        return Self.text(turns, title: session.displayTitle, id: id, all: all == true)
    }

    static func text(_ turns: [ConversationTurns.Turn], title: String, id: String, all: Bool) -> String {
        let shown = all ? turns : ConversationTurns.fitting(turns, limit: usual)
        let more = shown == turns ? "" : " Only its end: `kelp session read \(id.prefix(8)) --all` prints more."
        let said = shown.map { turn in
            switch turn.role {
            case .user: "## User" + (turn.at.map { " · " + $0 } ?? "") + "\n" + turn.text
            case .agent: "## Agent\n" + turn.text
            case .did: "(\(turn.text))"
            }
        }
        return (["“\(title)”, another chat in Kelp.\(more)"] + said).joined(separator: "\n\n")
    }
}

extension SessionGive: Handled {
    func handle(_ chats: ChatReading) throws -> Done {
        guard try chats.store.session(id) != nil else { throw RPCError.noSession(id) }
        guard let reader = try chats.store.session(to) else { throw RPCError.noSession(to) }
        guard chats.conversations.host(of: reader) == nil else {
            throw RPCError.invalidParams("An agent on a server can't read chats on this Mac.")
        }
        try chats.edit(to, false) { [id] in $0.given = ($0.given ?? []).filter { $0 != id } + [id] }
        return Done()
    }
}

extension Methods {
    static let chatReadingMethods: [any Answered.Type] = [SessionConversation.self, SessionGive.self]
}
