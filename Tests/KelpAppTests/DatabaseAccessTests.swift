import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinDatabases
@testable import KelpKit

// What agents may do with a project's database, at the end of its row: a Read | Ask | Free switch, or a word.

@MainActor private func end(_ db: DatabaseInfo) -> NSView {
    DatabasesPanel(app: AppModel(builtins: [])).agentsEnd(db)
}

/// Read, Ask and Free are the switch's three choices. Production stays at Read, with Ask and Free off. A database
/// agents can't read says its level in a word instead.
@MainActor
@Test(arguments: [
    (DatabaseInfo.Access.read, false, "Read"), (.ask, false, "Ask"), (.free, false, "Free"), (.free, true, "Read"),
    (.ask, true, "Read"), (.hidden, false, "Can’t See"), (.structure, false, "See Structure")
])
func aDatabaseRowSaysWhatAgentsMayDo(access: DatabaseInfo.Access, production: Bool, said: String) {
    let shown = end(DatabaseInfo(name: "shop", engine: .sqlite, access: access, production: production))
    if let part = shown as? CapsuleSegments {
        #expect(part.label(forSegment: part.selectedSegment) == said)
        #expect((0..<3).map(part.isEnabled(forSegment:)) == [true, !production, !production])
    } else {
        #expect((shown as? NSTextField)?.stringValue == said)
    }
}

/// The second line says where the database is and its environment, Production in red; under the database it copies,
/// a branch's copy is named by its branch and says agents there use it.
@MainActor @Test func aDatabasesSecondLineSaysWhereAndWhich() throws {
    var prod = DatabaseInfo(name: "orders", engine: .sqlite, path: "/p/orders.sqlite3", production: true)
    let said = DatabasePanelRows.detail(prod, branch: "main", under: false)
    #expect(said.string == "orders.sqlite3 · Production")
    let red = said.attribute(.foregroundColor, at: said.length - 1, effectiveRange: nil) as? NSColor
    #expect(red == .textRed)
    prod.production = false
    #expect(DatabasePanelRows.detail(prod, branch: "main", under: false).string == "orders.sqlite3 · Local")
    var copy = DatabaseInfo(name: "orders_fix", engine: .sqlite, path: "/p/orders-fix.sqlite3")
    copy.copy = BranchCopy(of: "orders", worktreeId: "w", at: Date())
    #expect(DatabasePanelRows.detail(copy, branch: "fix/orders", under: true).string == "agents here use it")
    let bare = BareApp(), app = bare.app
    app.workbench.workspaceId = bare.workspace.id
    let rows = DatabasePanelRows(panel: DatabasesPanel(app: app))
    let row = rows.database(copy, library: false, health: nil, under: true)
    let names = row.allSubviews(of: NSTextField.self).map(\.stringValue)
    #expect(names.contains(bare.workspace.branch) && !names.contains { $0.hasPrefix("Copy for") })
}

/// All My Databases say in their heading that agents don't see them.
@MainActor @Test func allMyDatabasesSayAgentsDontSeeThem() {
    let rows = DatabasePanelRows(panel: DatabasesPanel(app: AppModel(builtins: [])))
    let heading = rows.heading(.library(4), libraryOpen: false, activityOpen: true, only: nil)
    #expect(heading.allSubviews(of: NSTextField.self).contains { $0.stringValue == "hidden from agents" })
}

extension OneAtATime {
    /// Picking Free on a database's switch saves it, and the row comes back with Free chosen.
    @Test func pickingOnTheSwitchSavesIt() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let file = rig.repo + "/shop.sqlite3"
        let make = Process()
        make.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        make.arguments = [file, "CREATE TABLE t (a)"]
        try make.run()
        make.waitUntilExit()
        let panel = DatabasesPanel(app: rig.app)
        rig.show(panel, 300, 500)
        panel.viewDidAppear()
        @MainActor func part() -> CapsuleSegments? {
            let row = panel.rows.firstIndex {
                if case .database(let db, false) = $0 { db.name.hasPrefix("shop") } else { false }
            }
            return row.flatMap { panel.table.view(atColumn: 0, row: $0, makeIfNecessary: true) }?
                .allSubviews(of: CapsuleSegments.self).first
        }
        let shown = try #require(try await waitFor(20) { part()?.selectedSegment == 1 } ? part() : nil)   // Ask at first
        shown.selectedSegment = 2
        shown.sendAction(shown.action, to: shown.target)
        @MainActor func saved() -> DatabaseInfo? {
            rig.app.latest(DatabasesEvent.self, rig.workspace.id)?.databases.first { $0.name.hasPrefix("shop") }
        }
        #expect(try await waitFor(20) { saved()?.access == .free })
        #expect(try await waitFor(10) { part().map { $0 !== shown && $0.selectedSegment == 2 } == true })
    }
}
