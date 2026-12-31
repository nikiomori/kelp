import Agents
import Core
import Foundation
import GRDB

/// Text a session was given and hasn't typed yet: what was sent, and a child's report. When it is for a session that
/// isn't running, or stops running, it waits here and is typed once the session runs again (`LiveSession.giveBack`).
/// Limit: a running session's owed text is in memory, so a crash of the background service loses it.
struct OwedInput: Codable, FetchableRecord, PersistableRecord {
    var id: Int64?
    var session: String, text: String, draft = false, paste = false, report = false
    /// It was typed already, and the agent stopped before a turn of it ended: it is typed again unless a conversation
    /// was begun with it (`Conversations.forgetHeard`).
    var typed = false

    /// Whether it is said to the agent. A command by itself, or one for its shell, begins no conversation.
    var isMessage: Bool {
        !draft && !report && (paste || !text.hasPrefix("!") && (!text.hasPrefix("/") || text.contains(" ")))
    }

    static func of(_ session: String) -> QueryInterfaceRequest<Self> {
        filter(Column("session") == session).order(Column("id"))
    }
}

extension LiveSession.State {
    /// What it was given and hasn't typed, and before that what no turn has ended with. An agent that ended without a
    /// failure was told to by what was typed last.
    var owed: [OwedInput] {
        let id = record.id
        return (record.exitCode == 0 ? [] : kept.unheard) + (begunAnew.map { [OwedInput(session: id, text: $0)] } ?? [])
            + pendingPrompts.map { OwedInput(session: id, text: $0.text, draft: $0.draft, paste: $0.paste) }
            + reports.map { OwedInput(session: id, text: $0, report: true) }
    }

    /// The /new that was sent last, with no turn since. The agent starts again in the conversation before that one,
    /// which is all Kelp knows of until something is said, so it is sent again. (`turnStart` is noted a moment late.)
    private var begunAnew: String? {
        guard lastSentAt > max(lastInputAt ?? .distantPast, record.turnAt ?? .distantPast) else { return nil }
        return AgentManifest.beginsAnew(lastSent, in: record.agent) ? lastSent : nil
    }

    /// Called as a turn ends: the agent had what was typed. It had nothing if it only came up, which shows as a turn
    /// `guessed` before its screen took pastes, or as the first it says itself, a guess `before` it.
    mutating func heard(guessed: Bool, before: Bool) {
        if guessed ? kept.pasteMode : !before { kept.unheard = [] }
    }
}

extension Conversations {
    /// Forgets what was typed into the agent of `session`, which doesn't run, when it began a conversation with that:
    /// only what no conversation has goes in again. One on a host can't be looked at now, and counts as begun, because
    /// a message lost is better than one said twice.
    func forgetHeard(_ session: Session) throws {
        guard try store.owed(session.id).contains(where: \.typed),
            Self.named(session) != nil || host(of: session) != nil
                || chat(of: session, live: nil, limit: nil)?.turns.isEmpty == false
        else { return }
        try store.forgetTyped(session.id)
    }
}

extension WorkReader {
    /// What was said in a chat whose agent has begun no conversation with it yet, oldest first.
    func waiting(in session: Session) throws -> [String] {
        guard Conversations.named(session) == nil, usage.conversations.host(of: session) == nil else { return [] }
        // The store first: a chat that wakes takes them from there.
        let owed = try store.owed(session.id) + (live[session.id]?.state.withLock(\.owed) ?? [])
        return owed.filter(\.isMessage).map(\.text)
    }
}

extension LiveSession {
    /// Keeps in the store what the session, being paused, was given and hasn't typed, for its wake.
    func keepOwed(in store: Store) {
        Log.session.attempt("keeping what \(snapshot.id) hadn't typed") { try store.owe(takeOwed()) }
    }

    /// Gives the session the input that waited in the store while it didn't run.
    func giveBackOwed(from store: Store) {
        let id = snapshot.id
        giveBack(Log.session.attempt("reading what \(id) hadn't typed") { try store.takeOwed(id) } ?? [])
    }
}
