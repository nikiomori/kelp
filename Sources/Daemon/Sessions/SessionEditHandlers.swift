import Core
import Foundation

// session.move and session.rename: which screen a session is on, and its title.

extension SessionMove: Handled {
    func handle(_ sessions: Sessions) throws -> Done {
        guard let to = try sessions.store.worktree(worktreeId), !to.archived else {
            throw RPCError.noWorkspace(worktreeId)
        }
        let left = try sessions.wakeLocks.withLock(id) { () -> Worktree in
            guard
                let session = try sessions.existing(id)?.snapshot
                    ?? sessions.store.sessions().first(where: { $0.id == id })
            else {
                throw RPCError.noSession(id)
            }
            // The session's process keeps its folder, and a workspace elsewhere is other files, which only a new agent
            // can have.
            guard let from = try session.worktreeId.flatMap(sessions.store.worktree), from.path == to.path else {
                throw RPCError.invalidParams("Only a screen of the same folder can take it.")
            }
            try sessions.edit(id, held: true) { $0.worktreeId = worktreeId }
            // Sent before the reply, as a record written in the store is, so the app finds the session on its new
            // screen. Sent in its turn, not from here: a save that read the record just before the move would
            // otherwise be heard after it, and put the session back on its old screen until the next one.
            if let ls = sessions.existing(id) { ls.waitInOrder() }
            return from
        }
        try Self.unname(left, in: sessions)
        return Done()
    }

    /// A group with a chat's name is a new group again once no chat is left in it: the name went with the chat, and two
    /// rows would have it.
    private static func unname(_ group: Worktree, in sessions: Sessions) throws {
        let store = sessions.store
        let chats = try store.sessions().filter { $0.isAgent && $0.parent == nil && $0.status != .exited }
        let groups = try store.worktrees(repo: group.repoId).map(\.id)
        guard !group.note.isEmpty, !chats.contains(where: { $0.worktreeId == group.id }),
            chats.contains(where: { $0.title == group.note && groups.contains($0.worktreeId ?? "") })
        else { return }
        let free = try store.freeName(in: group.repoId)
        try store.update(Worktree.self, group.id) { if $0.note == group.note { $0.note = free } }
        sessions.notify(ChangedEvent.worktree)
    }
}

extension SessionRename: Handled {
    static let agents = AgentAccess.acts
    // the title shows on the user's row, so an agent renames only its own sessions and those it started
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ sessions: Sessions) throws -> Done {
        let title = title.plainLine   // by hand or by an agent: it shows on a row, a tab and in notifications
        try sessions.edit(id) { [title] in
            $0.title = title
            $0.titleManual = !title.isEmpty
        }
        return Done()
    }
}

extension Methods {
    static let sessionEditMethods: [any Answered.Type] = [SessionMove.self, SessionRename.self]
}
