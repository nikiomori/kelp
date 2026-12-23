import Core
import Foundation
import GitKit

extension SessionKill {
    /// Agents Overview may stop a chat it didn't start, one of the user's (`OverviewRules.reaches`), only once they
    /// allow it on its row, told what the chat's turn has done so far. Everyone else's call is held by the rules alone.
    func askUser(_ sessions: Sessions, conn: Int) async throws {
        let store = sessions.store, asks = sessions.asks
        guard let overview = try asks.overview(), try !store.started(id, by: overview.snapshot.id, mark: nil),
            let chat = try sessions.existing(id)?.snapshot ?? store.session(id)
        else { return }
        guard chat.status != .exited else { throw RPCError.refused("That chat has ended already.") }
        let workspace = try chat.worktreeId.flatMap { try store.worktree($0) }
        let project = try workspace.flatMap { try store.repo($0.repoId)?.name } ?? "No Project"
        let turn = try await soFar(sessions)
        try await asks.allow(
            .stop(project: project, chat: chat.displayTitle, turn: turn), from: overview,
            to: "stop “\(chat.displayTitle)”", conn: conn)
        guard turn != nil || sessions.existing(id)?.turnStarted == nil else {
            throw RPCError.refused("It began a turn before the user answered, which they weren't told: ask again.")
        }
    }

    /// The turn the chat is in, or nil between turns.
    private func soFar(_ sessions: Sessions) async throws -> OverviewAsk.Turn? {
        guard let chat = sessions.existing(id), let start = chat.turnStarted else { return nil }
        await chat.turnWorkDone()   // the snapshot its start took
        let changes = try await sessions.offloads.run {
            Log.session.attempt("what a turn changed so far") {
                try chat.turnBase.map {
                    try Git.changesSince(tree: $0, cwd: chat.turnDir ?? chat.snapshot.cwd, remotes: sessions.remotes)
                }
            } ?? nil
        }
        let lines = changes?.files ?? []
        return OverviewAsk.Turn(
            minutes: Int(Date().timeIntervalSince(start) / 60), added: lines.reduce(0) { $0 + $1.added },
            removed: lines.reduce(0) { $0 + $1.removed })
    }
}
