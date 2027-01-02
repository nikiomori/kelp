import Core
import Foundation

/// When each project was last on screen, kept in the daemon's UI state (`sidebar.opened`: project id → seconds since
/// 1970), so the list is the same after a restart.
@MainActor
@_spi(Window) public struct ProjectsOpened {
    static let key = "sidebar.opened", lately: TimeInterval = 7 * 86_400
    let app: AppModel
    package init(_ app: AppModel) { self.app = app }

    var times: [String: Int] {
        guard case .object(let all)? = app.uiState[Self.key] else { return [:] }
        return all.compactMapValues(\.int)
    }

    /// Notes that `project` is on screen now. Once an hour is close enough for "this week", so switching back and
    /// forth writes nothing.
    func note(_ project: String, now: Date = Date()) {
        let at = Int(now.timeIntervalSince1970)
        guard at - (times[project] ?? 0) >= 3600 else { return }
        app.uiState[Self.key] = .object(times.merging([project: at]) { $1 }.mapValues(JSONValue.int))
    }

    /// The projects opened in the last week, and the one on screen.
    package func recent(now: Date = Date()) -> Set<String> {
        let since = Int(now.timeIntervalSince1970 - Self.lately)
        let shown = app.workbench.workspaceId.flatMap { app.worktree($0)?.repoId }
        return Set(times.filter { $0.value >= since }.keys).union([shown].compactMap { $0 })
    }
}
