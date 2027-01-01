import AppKit
import Core
import CoreDatabases
import DesignKit
import KelpKit

/// The end of a project database's row: what agents may do with it. Read, Ask or Free is a switch; Production can only
/// be read, so its Ask and Free are off. A database agents can't see, or see only the structure of, says so in grey
/// instead, because a switch with nothing on reads as broken. The row's menu (Agents) sets any of the five.
extension DatabasesPanel {
    static let switchChoices: [DatabaseInfo.Access] = [.read, .ask, .free]

    func agentsEnd(_ db: DatabaseInfo) -> NSView {
        guard Self.switchChoices.contains(db.agentAccess) else {
            let said = DatabaseSheet.small(DatabaseLook.title(db.agentAccess))
            said.toolTip = DatabaseLook.meaning(db.agentAccess)
            said.setContentCompressionResistancePriority(.required, for: .horizontal)
            return said
        }
        return accessSwitch(db)
    }

    func accessSwitch(_ db: DatabaseInfo) -> CapsuleSegments {
        let part = CapsuleSegments(
            labels: [
                String(localized: "Read (agents)", defaultValue: "Read"),
                String(localized: "Ask (agents)", defaultValue: "Ask"),
                String(localized: "Free (agents)", defaultValue: "Free")
            ],
            name: String(localized: "Agents"), target: self, action: #selector(accessPicked(_:)))
        part.controlSize = .mini
        part.selectedSegment = Self.switchChoices.firstIndex(of: db.agentAccess) ?? -1
        for (i, access) in Self.switchChoices.enumerated() {
            part.setToolTip(DatabaseLook.title(access) + ": " + DatabaseLook.meaning(access), forSegment: i)
            if db.production, access != .read { part.setEnabled(false, forSegment: i) }
        }
        part.setContentCompressionResistancePriority(.required, for: .horizontal)
        return part
    }

    @objc private func accessPicked(_ sender: CapsuleSegments) {
        let row = table.row(for: sender)
        guard rows.indices.contains(row), case .database(var db, library: false) = rows[row],
            Self.switchChoices.indices.contains(sender.selectedSegment)
        else { return }
        db.access = Self.switchChoices[sender.selectedSegment]
        let wid = workspace, app = app
        Task { await app.call(DatabaseSave(worktreeId: wid, database: db)) }
    }
}
