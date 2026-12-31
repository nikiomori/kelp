import Agents
import Core
import Foundation

/// ⌘P's search of what was said in any chat, and the way into one that has no row.
struct ChatSearch: Sendable {
    let setup: SessionSetup, start: @Sendable (String, AgentManifest, String?, Sessions.Launch) throws -> Session
    private var usage: AgentUsage { setup.agentUsage }

    init(_ sessions: Sessions) { (setup, start) = (sessions.setup, sessions.spawn) }

    func find(_ query: String, whole: Bool) async throws -> ChatFind.Result {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count >= ChatIndex.shortest else {
            return .init(chats: [], isReading: false)
        }
        let conversations = usage.conversations
        let isRead = await usage.chatIndex.catchUp(within: whole ? nil : 0.3) { conversations.places() }
        let rows = try rows()
        let chats = try usage.chatIndex.find(query).map { found in
            let row = rows[Self.key(found.agent, found.id)], title = row?.title ?? ""
            return ChatHit(
                agent: found.agent, id: found.id, title: title.isEmpty ? found.title : title, line: found.line,
                isUsers: found.isUsers, at: found.at, session: row?.id)
        }
        return .init(chats: chats, isReading: !isRead)
    }

    func open(_ agent: String, _ id: String) throws -> Session {
        if let row = try rows()[Self.key(agent, id)] { return row }
        guard let chat = try usage.chatIndex.chat(agent, id) else {
            throw RPCError.invalidParams("That chat is gone: its agent keeps it no longer.")
        }
        var manifest = try setup.manifest(agent, command: nil)
        guard let flag = manifest.resumeIdFlag else {
            throw RPCError.invalidParams("\(manifest.name) can't go on with a conversation by its id")
        }
        manifest.args += [flag, id]
        var launch = Sessions.Launch()
        (launch.title, launch.titleIsAuto) = (chat.title.isEmpty ? nil : chat.title, true)
        launch.profile = account(holding: chat)
        launch.isAsleep = true
        let (cwd, workspace) = try setup.resumePlace(chat.folder, worktreeId: nil)
        return try start(cwd, manifest, workspace, launch)
    }

    /// The rows by the chats they are in. Of two in one chat it is the one that still runs, or else the newer.
    private func rows() throws -> [String: Session] {
        var rows: [String: Session] = [:]
        for session in try setup.store.sessions() where session.isChat && !session.argv.contains("--fork-session") {
            guard let agent = session.agent, let id = Conversations.named(session) ?? given(session) else { continue }
            let key = Self.key(agent, id)
            if session.status != .exited || rows[key]?.status ?? .exited == .exited { rows[key] = session }
        }
        return rows
    }

    /// The id Kelp started its chat under, for an agent that takes one.
    private func given(_ session: Session) -> String? {
        let flag = AgentManifest.presets.first { $0.id == session.agent }?.sessionIdFlag
        guard let flag, let at = session.argv.lastIndex(of: flag), at + 1 < session.argv.count else { return nil }
        return session.argv[at + 1]
    }

    /// pi names a chat by its file or by the id at the end of the file's name.
    private static func key(_ agent: String, _ id: String) -> String {
        let id = id.hasSuffix(".jsonl") ? String(id.dropLast(6).suffix(36)) : id
        return agent + " " + id.lowercased()
    }

    /// The account profile whose folder the chat lies in.
    private func account(holding chat: ChatIndex.Found) -> String? {
        guard let path = URL(string: chat.file)?.path else { return nil }
        let own = usage.settings[SettingKeys.accounts].first {
            $0["agent"]?.string == chat.agent && $0["dir"]?.string.map { Paths.inside(path, $0) } == true
        }
        return own?["name"]?.string
    }
}

extension ChatFind: AsyncHandled {
    func handle(_ search: ChatSearch) async throws -> Result { try await search.find(query, whole: whole == true) }
}

extension ChatOpen: Handled {
    func handle(_ search: ChatSearch) throws -> Session { try search.open(agent, id) }
}
