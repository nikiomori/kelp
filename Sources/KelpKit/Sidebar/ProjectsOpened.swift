// Which projects were opened lately, for the sidebar's Recent list (Settings › Sidebar › Projects), and the row that
// folds the others.
import AppKit
import Core
import DesignKit
import Foundation

/// When each project was last on screen, kept in the daemon's UI state (`sidebar.opened`: project id → seconds since
/// 1970), so the list is the same after a restart.
@MainActor
struct ProjectsOpened {
    static let key = "sidebar.opened", lately: TimeInterval = 7 * 86_400
    let app: AppModel
    init(_ app: AppModel) { self.app = app }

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
    func recent(now: Date = Date()) -> Set<String> {
        let since = Int(now.timeIntervalSince1970 - Self.lately)
        let shown = app.workbench.workspaceId.flatMap { app.worktree($0)?.repoId }
        return Set(times.filter { $0.value >= since }.keys).union([shown].compactMap { $0 })
    }
}

extension SidebarController {
    /// The projects the list keeps when it shows only recent ones (`SidebarTree.recent`), or nil when it shows all.
    var recentProjects: Set<String>? {
        app.settings[SettingKeys.sidebarProjects] == "recent" ? ProjectsOpened(app).recent() : nil
    }

    /// Whether the row of older projects is open. It starts folded.
    var olderOpen: Bool {
        get { app.uiState["sidebar.olderOpen"]?.bool ?? false }
        set { app.uiState["sidebar.olderOpen"] = newValue ? .bool(true) : nil }
    }
}

extension SidebarCell {
    /// Lays out the row that folds the older projects: the chevron in the icon's place, then how many.
    func layoutOlder() {
        icon.symbolConfiguration = .chrome(Metrics.iconSmall)
        icon.contentTintColor = ink(.faint)
        fillSlot(icon)
        layout(row: [slot, title])
    }

    func showOlder() {
        let open = owner?.olderOpen == true
        title.stringValue = String(localized: "\(node.older.count) older projects")
        paint(ink(.dim))
        icon.image = .symbol(open ? "chevron.down" : "chevron.right")
        say([title.stringValue, open ? String(localized: "Expanded") : String(localized: "Collapsed")])
    }
}
