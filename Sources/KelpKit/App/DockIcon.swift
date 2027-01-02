import AppKit
import Core
import DesignKit

/// Kelp's Dock icon as a small status display, chosen in its Dock menu as in Activity Monitor. It shows the agents, how
/// full the plan is, or the plain icon. It is drawn when what it shows changes, with no clock running.
@MainActor
package final class DockIcon {
    private let app: AppModel
    private let view = DockFaceView()
    @_spi(Window) public init(app: AppModel) { self.app = app }

    @_spi(Window) public func start() {
        if AppIcon.canChoose { followChoice() }
        track(owner: self) { [app] in
            Self.face(app)
        } changed: { [weak self] in
            self?.show($0)
        }
    }

    /// Shows the icon chosen in Settings: the last one at once, so the app's own doesn't show first, then the setting.
    private func followChoice() {
        show(AppIcon.last())
        track(owner: self) { [app] in
            Self.choice(app)
        } changed: { [weak self] in
            guard let icon = $0, icon != AppIcon.last() else { return }
            icon.keep()
            self?.show(icon)
        }
    }

    /// The icon chosen in Settings, or nil until the settings have arrived.
    static func choice(_ app: AppModel) -> AppIcon? {
        guard app.settings.loaded else { return nil }
        return AppIcon(rawValue: app.settings[SettingKeys.appIcon]) ?? .own
    }

    private func show(_ icon: AppIcon) {
        NSApp.applicationIconImage = icon.dockImage
        view.needsDisplay = true   // the agents and the plan are drawn over the icon
        NSApp.dockTile.display()
    }

    private func show(_ face: DockFace) {
        view.face = face
        NSApp.dockTile.contentView = face == .icon ? nil : view
        NSApp.dockTile.display()
    }

    /// Returns the menu shown on a right-click on the icon, which lists the agents waiting for you, as Mail's Dock menu
    /// offers what's new. A permission can be answered from here without Kelp coming forward, as from its banner.
    @_spi(Window) public func menu() -> NSMenu {
        let menu = NSMenu()
        for s in AttentionQueue(app).sessions { add(s, to: menu) }
        let busy = Self.onSidebar(app).filter { $0.isChat && $0.shownStatus == .working }.count
        if busy > 0 { menu.addItem(withTitle: String(localized: "\(busy) working"), action: nil, keyEquivalent: "") }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.add(String(localized: "New Chat")) { [app] in
            NSApp.activate()
            app.workbench.newChat()
        }
        for add in app.extensions.all.dockMenu { add(menu) }
        menu.addChoiceMenu(SettingKeys.dockIcon, app, title: String(localized: "Dock Icon"), tryOn: false)
        return menu
    }

    private func add(_ s: Session, to menu: NSMenu) {
        let worktree = app.worktree(s.worktreeId),
            place = app.groupName(worktree) ?? app.projectName(worktree?.repoId) ?? ""
        let name = app.catalog.displayName(s), icon = app.catalog.icon(s.agent, size: 16)
        let show: @MainActor @Sendable () -> Void = { [app] in
            NSApp.activate()
            app.workbench.focus(session: s.id)
        }
        guard s.asksPermission else {
            let state =
                s.status == .waiting
                ? String(localized: "needs you")
                : s.status == .error ? String(localized: "failed") : String(localized: "finished")
            Self.fit(menu.add("\(name) — \(state) · \(place)", show)).show(icon)
            return
        }
        let answers = NSMenu()
        for (word, action) in [(String(localized: "Allow"), "allow"), (String(localized: "Deny"), "deny")] {
            answers.add(word) { [app] in
                app.notifier?.answer(s.id, action, question: s.summary, questionId: s.questionId)
            }
        }
        answers.addItem(.separator())
        answers.add(String(localized: "Open in Kelp"), show)
        Self.fit(menu.add("\(name) — \(s.summary) · \(place)", submenu: answers)).show(icon)
    }

    /// The most letters a row shows. A permission question can be a long command, which stretched the whole menu
    /// across the screen.
    static let rowLetters = 60
    /// Cuts a row longer than `rowLetters` with "…", its whole text in its tooltip.
    @discardableResult static func fit(_ item: NSMenuItem) -> NSMenuItem {
        guard item.title.count > rowLetters else { return item }
        item.toolTip = item.title
        item.title = String(item.title.prefix(rowLetters - 1)) + "…"
        return item
    }

    /// Returns what the Dock icon shows. With nothing to show (no agents, or no plan numbers), the plain icon stands
    /// in. The built-in that reads plan limits gives the numbers (`Contributions.dockUsage`).
    static func face(_ app: AppModel) -> DockFace {
        switch app.settings[SettingKeys.dockIcon] {
        case "usage": return app.extensions.all.dockUsage?() ?? .icon
        case "agents":
            let cells = cells(onSidebar(app))
            return cells.isEmpty ? .icon : .agents(cells)
        default: return .icon
        }
    }

    /// Returns the sessions in workspaces on the sidebar, because an archived workspace isn't loaded.
    private static func onSidebar(_ app: AppModel) -> [Session] {
        app.sessions.filter { app.worktree($0.worktreeId).map { !$0.archived } == true }
    }

    /// Returns the agents' marks in the order to deal with them.
    static func cells(_ sessions: [Session]) -> [DockFace.Cell] { sessions.compactMap(cell).sorted() }

    package static func cell(_ session: Session) -> DockFace.Cell? {
        guard session.isChat else { return nil }
        switch session.shownStatus {
        case .waiting: return .asks
        case .error: return .failed
        case .working: return .working
        case .done: return session.unread && session.parent == nil ? .done : nil   // a child's goes to its parent
        default: return nil
        }
    }
}
