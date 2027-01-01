import AppKit
import Core
import CoreDatabases
import DesignKit
import KelpKit

/// The agents in the Databases panel: the logo of one on the database it works with, and a row with Ask Again for a
/// chat whose changes go through without asking.
extension DatabasesPanel {
    /// Shows the panel with what the chat `session` ran, in the workspace of the database it worked with.
    static func show(_ session: String, in worktree: String?, _ app: AppModel) {
        if let worktree, worktree != app.workbench.workspaceId { app.workbench.show(workspace: worktree) }
        app.workbench.showPanel("databases")
        DispatchQueue.main.async {   // the inspector builds the panel on the next run-loop turn
            guard let panel = app.workbench.builtPanel("databases") as? DatabasesPanel else { return }
            panel.activityOpen = true
            panel.filter(session)
        }
    }

    /// Draws the rows again when an agent comes to one of the databases or leaves it, or stops asking.
    func followAgents() {
        track(owner: self, now: false) { [app] in
            let agents = AgentsAtDatabases.of(app), here = app.workbench.workspaceId ?? ""
            return agents.lit.filter { $0.worktree == here }.map { "\($0.database) \($0.session)" }.sorted()
                + agents.allowed(in: here).map { "\($0.key) \($0.value)" }.sorted()
        } changed: { [weak self] _ in
            self?.reload()
        }
    }
}

extension DatabasePanelRows {
    /// The logos of the agents that work with the database now.
    func agentsAt(_ db: DatabaseInfo) -> [NSView] {
        AgentsAtDatabases.of(app).working(at: db.name, in: panel.workspace).compactMap { session in
            guard let logo = app.catalog.icon(session.agent, size: Metrics.tileRow) else { return nil }
            let icon = NSImageView(image: logo)
            icon.toolTip = String(localized: "\(session.title) works with it")
            return icon
        }
    }

    /// The row of a chat whose changes go through without asking: its agent's logo, its name, and Ask Again.
    func allowsAll(_ sid: String) -> NSView {
        let session = app.session(sid)
        let icon = NSImageView(
            image: app.catalog.icon(session?.agent, size: Metrics.tileRow) ?? .symbol(DatabaseLook.symbol))
        let said = NSTextField(wrappingLabelWithString: String(localized: "changes rows without asking"))
        said.font = .ui(TextSize.caption)
        said.textColor = .secondaryLabelColor
        said.isSelectable = false
        said.maximumNumberOfLines = 2
        said.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let words = stack([NSTextField.label(session?.title ?? "", font: .ui(TextSize.row)), said])
        let ask = ClosureButton(title: String(localized: "Ask Again")) { [app] in
            AgentsAtDatabases.of(app).askAgain(sid)
        }
        ask.controlSize = .small
        ask.bezelStyle = .push
        return line([icon, words, NSView(), ask], inset: Metrics.inset + 19 + Metrics.gap, trailing: Metrics.inset)
    }
}
