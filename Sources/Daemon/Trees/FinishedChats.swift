import Core
import Foundation
import GRDB
import GitKit

extension Trees {
    /// Ends a task that was just merged, by `pr` unless it went in by itself: its workspace is put away with its chat,
    /// unless the user stepped in or something there isn't over. Either way the chat is marked as finished, by which
    /// Agents Overview and the chat itself say so.
    func finish(_ task: TreeTask, _ pr: GitHub.PullRequest? = nil) {
        guard let id = task.worktreeId, let chat = task.chat.flatMap(chat), chat.status != .exited,
            chat.worktreeId == id
        else { return }
        hands.close(id, pr) { [hands] in
            // Marked after that, because a chat marked before is one that stayed, or was brought back (`isHeld`).
            Log.session.attempt("marking \(chat.id) as finished") { try hands.edit(chat.id) { $0.landed = Date() } }
        }
    }
}

extension Workspaces {
    /// Whether a workspace stays because of the user: they wrote in a chat there or have it open. One of a goal's task
    /// also stays when they started something there themselves, or it was left to them before. `here` is who is still
    /// on it, of whom the agent that made it may be in another workspace.
    /// Limit: a chat only the phone shows doesn't count as open.
    func isHeld(_ workspace: Worktree, _ here: [Session]) throws -> Bool {
        let here = here.filter { $0.worktreeId == workspace.id }
        if !here.isEmpty && clients.uiState.workspace?.id == workspace.id
            || here.contains(where: { $0.userWrote == true || sessions.existing($0.id)?.isAttached == true })
        {
            return true
        }
        let chats = try store.taskChats(in: workspace.id)
        guard !chats.isEmpty else { return false }
        // Left to them until they close it. An agent that can't be resumed ended before the mark, as its chat was put
        // away, so it still counts once that is brought back.
        let wasLeft = try store.sessions().contains { chat in
            guard chat.worktreeId == workspace.id, let landed = chat.landed else { return false }
            return chat.status != .exited || chat.statusAt.map { $0 <= landed } == true
        }
        return try wasLeft
            || here.contains { try !store.lineage($0.id).contains { one in chats.contains { one.goes(by: $0) } } }
    }

    /// Whether every commit of a merged task's branch is on a remote branch. One that isn't was never pushed, so the
    /// pull request went in without it.
    /// Limit: GitHub may delete the branch after a merge, and a fetch then drops it here too. Its commits still count
    /// when they end where the pull request did (`tidyBranch`), but not when GitHub had brought the branch up to date
    /// since, so that chat stays open.
    func isPushed(_ checkouts: [(repo: String, folder: String)]) throws -> Bool {
        try checkouts.allSatisfy { _, folder in
            let count = ["rev-list", "--count", "HEAD", "--not", "--remotes"]
            return try Git.line(count, cwd: folder, remotes: remotes) == "0"
        }
    }
}

extension Store {
    /// The chats that the goals' tasks in a workspace were given to, as those tasks name them. A goal that is over
    /// counts as well.
    func taskChats(in workspace: String) throws -> [String] {
        try db.read { try TaskTree.fetchAll($0) }.flatMap(\.tasks).filter { $0.worktreeId == workspace }
            .compactMap(\.chat)
    }
}

extension SessionKeep: Handled {
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ follows: PRFollows) throws -> Done {
        guard try follows.trees.store.session(id) != nil else { throw RPCError.noSession(id) }
        try follows.trees.hands.edit(id) { ($0.landed, $0.userWrote) = (nil, true) }
        return Done()
    }
}
