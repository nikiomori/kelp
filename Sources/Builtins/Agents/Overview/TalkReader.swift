import Core
import KelpKit
import SwiftUI

/// The conversations the page shows. Each is read by a chat's own model, which reads one time after the other and lets
/// each finish, however fast the agent goes on.
@MainActor
final class TalkReader {
    /// Read elsewhere, for one that has no model's words yet.
    private let given: [String: [SessionConversation.Turn]]
    private var models: [String: ChatModel] = [:]
    /// The version each was read at last.
    private var seen: [String: String] = [:]
    /// Taken apart once for as long as they stay the same.
    private var taken: [String: (turns: [SessionConversation.Turn], rounds: [TalkRound])] = [:]
    private var watched: WatchedSet?
    /// Those read, the ones shown last first.
    private var recent: [String] = []
    /// How many out of sight are kept, so that going back to one shows it at once.
    static let kept = 8

    init(_ turns: [String: [SessionConversation.Turn]] = [:]) { given = turns }

    /// Reads those of `chats` that changed since. `chats` are what the page shows now, each with its version.
    func read(_ chats: [String: String], _ app: AppModel) {
        if watched == nil { watched = WatchedSet(.conversation, in: app) }
        watched?.keys = Set(chats.keys)
        letGo(but: chats)
        for (id, version) in chats where seen[id] != version {
            seen[id] = version
            let model = model(id, app)
            Task { [weak self] in
                await model.refresh()
                if model.failed != nil { self?.seen[id] = nil }   // its server is away: tried again the next time
            }
        }
    }
    func stop() { watched?.keys = [] }

    /// Long chats take memory, and the page may stay open for days.
    private func letGo(but shown: [String: String]) {
        recent = shown.keys + recent.filter { shown[$0] == nil }
        for id in recent.dropFirst(shown.count + Self.kept) {
            (models[id], seen[id], taken[id]) = (nil, nil, nil)
        }
        recent = Array(recent.prefix(shown.count + Self.kept))
    }

    func rounds(_ chat: String, _ app: AppModel) -> [TalkRound] {
        let turns = model(chat, app).conversation?.turns ?? given[chat] ?? []
        if let taken = taken[chat], taken.turns == turns { return taken.rounds }
        let rounds = TalkRound.all(turns)
        taken[chat] = (turns, rounds)
        return rounds
    }

    /// Whether more was said in `chat` before what was read of it.
    func hasEarlier(_ chat: String, _ app: AppModel) -> Bool { model(chat, app).canLoadEarlier }
    func readEarlier(_ chats: [String], _ app: AppModel) {
        for chat in chats { Task { await model(chat, app).loadEarlier() } }
    }

    /// What reads a chat, and draws its words: it knows the files they name.
    func model(_ chat: String, _ app: AppModel) -> ChatModel {
        if let model = models[chat] { return model }
        let model = ChatModel(id: chat, app: app)
        models[chat] = model
        return model
    }
}

/// Has the chats read again as they go on. By itself, so a step of some agent draws nothing of the page anew.
struct TalkReads: View {
    let chats: [Session], reader: TalkReader, app: AppModel

    var body: some View {
        let versions = Dictionary(chats.map { ($0.id, version($0)) }, uniquingKeysWith: { a, _ in a })
        Color.clear.onChange(of: versions, initial: true) { reader.read(versions, app) }
            .onDisappear { reader.stop() }
    }

    /// What tells a changed conversation from the one read: its file's version, and its chat's status.
    private func version(_ chat: Session) -> String {
        let version = app.latest(ConversationEvent.self, chat.id)?.version ?? ""
        return "\(version) \(chat.status) \(chat.statusAt ?? chat.createdAt)"
    }
}
