import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinDatabases
@testable import DesignKit

/// A list's selection has the hover's continuous corners, not circular ones: drawn big enough for the two to part, each
/// pixel where they disagree is filled as the continuous shape has it.
@MainActor @Test func aRowsSelectionHasContinuousCorners() throws {
    let radius: CGFloat = 100
    let row = ListRowView(radius: radius, selection: .black)
    row.frame = NSRect(x: 0, y: 0, width: 420, height: 240)
    row.isSelected = true
    let rep = try #require(row.bitmapImageRepForCachingDisplay(in: row.bounds))
    row.cacheDisplay(in: row.bounds, to: rep)
    let scale = CGFloat(rep.pixelsWide) / row.bounds.width
    let pill = row.bounds.insetBy(dx: Metrics.rowPlateInset, dy: 1)
    let continuous = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: pill).cgPath
    let circular = CGPath(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil)
    var checked = 0
    for px in 0..<Int(radius * 1.6 * scale) {
        for py in 0..<Int(radius * 1.6 * scale) {
            // A pixel in the bottom left corner, wholly in or wholly out of the continuous shape.
            let x = pill.minX + CGFloat(px) / scale, y = pill.minY + CGFloat(py) / scale, side = 1 / scale
            let corners = [(x, y), (x + side, y), (x, y + side), (x + side, y + side)].map {
                continuous.contains(CGPoint(x: $0.0, y: $0.1))
            }
            let centre = CGPoint(x: x + side / 2, y: y + side / 2)
            guard Set(corners).count == 1, circular.contains(centre) != corners[0] else { continue }
            // The bitmap's rows run from the top.
            let alpha = rep.colorAt(x: Int(x * scale), y: rep.pixelsHigh - 1 - Int(y * scale))?.alphaComponent ?? 0
            #expect((alpha > 0.5) == corners[0], "at \(centre)")
            checked += 1
        }
    }
    #expect(checked > 10)   // the shapes do part there
}

extension AppOfItsOwn {
    /// The import sheet's list is a list like the others: its rows light up under the pointer (`ListRowView`).
    @Test func theImportListsRowsLightUpUnderThePointer() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let sheet = DatabaseSheet(app: rig.app, worktreeId: rig.workspace.id)
        let source = ImportSource(id: "pgadmin", name: "pgAdmin", count: 0, engines: [.postgres], passwords: "none")
        let pane: NSTableViewDelegate = DatabaseImportPane(sheet: sheet, source: source, file: "/nonexistent.json")
        #expect(pane.tableView?(NSTableView(), rowViewForRow: 0) is ListRowView)
    }
}
