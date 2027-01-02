// The sidebar's Recent list (Settings › Sidebar › Projects, `ProjectsOpened`), and the row that folds the others.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit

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
