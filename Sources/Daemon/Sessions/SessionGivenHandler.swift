import Core
import Foundation

extension SessionGiven: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: id) }
    static var quick: Bool { true }   // the agent waits for its hook
    /// Limit: only Claude Code and Codex are known to take a hook's words. Chats on a server have no `kelp hook`.
    func handle(_ addons: AgentAddons) throws -> String? {
        guard let ls = addons.live[id], [Session.claudeAgent, Session.codexAgent].contains(ls.snapshot.agent),
            let project = try ls.snapshot.worktreeId.flatMap({ try addons.setup.store.worktree($0) })?.repoId
        else { return nil }
        let key = GivenPages.key(project)
        let pages = try addons.setup.store.uiState(prefix: key)[key]?.array?.compactMap(\.string) ?? []
        let lines = pages.map { address in
            let file = GivenPages.file(address, project, in: addons.setup.root).path
            return GivenPages.line(address, file: FileManager.default.fileExists(atPath: file) ? file : nil)
        }
        let new = ls.untold(lines)
        return new.isEmpty ? nil : GivenPages.note(new)
    }
}

extension LiveSession {
    /// Claude Code and Codex cut a hook's words at about 10,000 characters.
    private static let most = 8000

    /// Those of `lines` its conversation wasn't told yet, which it is now; what is too much for one prompt comes with
    /// the next. Limit: kept in memory, so a chat that was
    /// paused, or is another kelpd's now, is told once more.
    fileprivate func untold(_ lines: [String]) -> [String] {
        state.withLock { st in
            if st.told?.conversation != st.kept.transcript { st.told = nil }
            var length = 0
            let new = lines.filter { st.told?.lines.contains($0) != true }.prefix {
                length += $0.count
                return length < Self.most
            }
            st.told = (st.kept.transcript, (st.told?.lines ?? []).union(new))
            return Array(new)
        }
    }
}
