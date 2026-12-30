import Foundation

/// What `kelp agents` lists: the agents that run, with those that need someone first. Rows keep their order among
/// equals, so a list read on a phone doesn't reshuffle while nothing about it changed.
public enum AgentBoard {
    public struct Row: Sendable, Equatable {
        public var session: Session, title: String, detail: String
        public var id: String { session.id }
        public var status: AgentStatus { session.status }
    }

    private static let order: [AgentStatus] = [.waiting, .error, .working, .done, .idle]

    public static func rows(_ sessions: [Session], worktrees: [Worktree], repos: [Repo]) -> [Row] {
        let byId = Dictionary(sessions.map { ($0.id, $0) }) { a, _ in a }
        func project(_ session: Session) -> String? {
            let repo = worktrees.first { $0.id == session.worktreeId }?.repoId
            return repos.first { $0.id == repo }?.name
        }
        func rank(_ session: Session) -> Int { order.firstIndex(of: session.status) ?? order.count }
        let running = sessions.filter { $0.isAgent && order.contains($0.status) }
        return running.sorted { (rank($0), $0.createdAt, $0.id) < (rank($1), $1.createdAt, $1.id) }.map { session in
            let title =
                (session.parent.flatMap { byId[$0] }.map { $0.displayTitle + " › " } ?? "") + session.displayTitle
            let asks = [.waiting, .error].contains(session.status) && !session.summary.isEmpty   // Only while asking.
            let detail = [session.status.label, project(session), asks ? session.summary : nil].compactMap(\.self)
                .joined(
                    separator: " · ")
            return Row(session: session, title: plain(title), detail: plain(detail))
        }
    }

    /// Returns the number of agents stopped to save memory. Nothing happens in them, so they are counted, not listed.
    public static func paused(_ sessions: [Session]) -> Int {
        sessions.filter { $0.isAgent && $0.status == .paused }.count
    }

    /// Replaces control characters in text with spaces. Titles and summaries come from what agents print, and a real
    /// terminal would obey an escape sequence in them.
    static func plain(_ text: String) -> String {
        String(
            String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 })
        )
    }
}
