import AppKit
import Core
import CoreDatabases
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinDatabases
@_spi(Window) @testable import KelpKit

/// The arrows of a key cell, by row: shown or not.
@MainActor private func arrows(_ grid: ResultGrid) -> [Bool] {
    (0..<grid.table.numberOfRows).map { row in
        let cell = grid.table.view(atColumn: 2, row: row, makeIfNecessary: false) as? NSStackView
        return cell?.arrangedSubviews.last?.isHidden == false
    }
}

/// A foreign key's arrow shows on the row under the pointer and the rows selected, not on every row; the column's
/// header says the table it leads to; the rows have stripes and no lines between the cells.
@MainActor @Test func aForeignKeysArrowShowsOnTheRowsInHand() {
    let grid = ResultGrid()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    defer { withExtendedLifetime(window) {} }
    window.contentView = grid.scroll
    let key = DatabaseSchema.Column(
        name: "customer_id", type: "integer", nullable: false, primary: false, references: "customers.id")
    grid.show(columns: ["id", "customer_id"], rows: [["1", "30"], ["2", "10"], ["3", "59"]], info: [key])
    window.display()
    #expect(grid.table.tableColumns[2].headerCell.stringValue.contains("→ customers"))
    #expect((grid.table.rowView(atRow: 0, makeIfNecessary: false) as? GridRowView)?.columnLines == false)
    #expect(arrows(grid) == [false, false, false])
    grid.table.selectRowIndexes([1], byExtendingSelection: false)
    #expect(arrows(grid) == [false, true, false])
    let over = grid.table.convert(NSPoint(x: 40, y: grid.table.rect(ofRow: 2).midY), to: nil)
    let moved = NSEvent.mouseEvent(
        with: .mouseMoved, location: over, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
    grid.table.mouseMoved(with: moved!)
    #expect(arrows(grid) == [false, true, true])
    grid.table.mouseExited(with: moved!)
    grid.table.deselectAll(nil)
    #expect(arrows(grid) == [false, false, false])
}

/// The top line names what is shown in full ink; a query has the run bar under its statement and no foot, a table
/// the foot and no run bar.
@MainActor @Test func aQueryHasItsRunBarAndATableItsFoot() {
    let tab = DatabaseTab(uri: "db:w1/shop?table=orders", app: AppModel(builtins: []))
    tab.mode = .table("orders")   // as once its rows are read
    tab.arrange()
    #expect(tab.pageTitle.stringValue == "orders" && tab.capsule.stringValue == "shop")
    #expect(tab.runner.isHidden && !tab.foot.isHidden)
    tab.mode = .query
    tab.arrange()
    #expect(tab.pageTitle.stringValue == "Query")
    #expect(!tab.runner.isHidden && tab.foot.isHidden && !tab.run.isHidden)
}

/// What a statement gave is on its run bar; why it couldn't run is there too, in red, where the empty page said
/// "<database> Said No" before.
@MainActor @Test func aStatementsAnswerIsOnItsRunBar() async {
    let tab = DatabaseTab(uri: "db:w1/shop", app: AppModel(builtins: []))
    tab.mode = .query
    tab.arrange()
    tab.ranSays("60 rows · 4 ms")
    #expect(tab.ran.stringValue == "60 rows · 4 ms" && tab.ranMark.isHidden && tab.ranAsk.isHidden)
    _ = await tab.query("SELECT emial FROM customers")   // no daemon here: the call fails
    #expect(tab.ran.stringValue.hasPrefix("Couldn’t run: "), "\(tab.ran.stringValue)")
    #expect(tab.ran.textColor == .textRed && !tab.ranMark.isHidden)
    #expect(tab.ranAsk.isHidden)   // no agent to ask
    func texts(_ v: NSView) -> [String] {
        [(v as? NSTextField)?.stringValue].compactMap { $0 } + v.subviews.flatMap(texts)
    }
    #expect(!texts(tab.empty).contains { $0.contains("Said No") })
}
