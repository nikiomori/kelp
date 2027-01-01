import AppKit
import Core
import CoreDatabases
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinDatabases
@testable import DesignKit

extension AppOfItsOwn {
    /// The import sheet's list is a list like the others: its rows light up under the pointer (`ListRowView`).
    @Test func theImportListsRowsLightUpUnderThePointer() {
        let bare = BareApp()
        let sheet = DatabaseSheet(app: bare.app, worktreeId: bare.workspace.id)
        let source = ImportSource(id: "pgadmin", name: "pgAdmin", count: 0, engines: [.postgres], passwords: "none")
        let pane: NSTableViewDelegate = DatabaseImportPane(sheet: sheet, source: source, file: "/nonexistent.json")
        #expect(pane.tableView?(NSTableView(), rowViewForRow: 0) is ListRowView)
    }
}
