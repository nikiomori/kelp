import AppKit
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

extension Table {
    fileprivate var titles: [String] { table.tableColumns.map(\.title) }
    fileprivate var widths: [CGFloat] { table.tableColumns.map(\.width) }

    fileprivate func setWidths(_ widths: [CGFloat]) {
        for (column, width) in zip(table.tableColumns, widths) { column.width = width }
    }

    /// Chooses `title` in the menu of a column's name.
    func choose(_ title: String, column: Int) throws {
        let menu = NSMenu()
        csv.columnMenu(menu, column)
        try Self.choose(title, in: menu)
    }

    static func choose(_ title: String, in menu: NSMenu) throws {
        let item = try #require(menu.items.first { $0.title == title }), action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }
}

extension OneAtATime {
    /// ⌘C copies the rows chosen as they are shown, every column of them, as a spreadsheet takes them.
    @Test func theRowsChosenAreCopiedAsShown() {
        let shown = Table("name,note\nB,\"two\nlines\"\nA\nC,\"say \"\"hi\"\"\"\nD,a\tb\n")
        shown.table.sortDescriptors = [NSSortDescriptor(key: "0", ascending: true)]
        shown.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        shown.table.copy(nil)
        for type in [NSPasteboard.PasteboardType.string, .tabularText] {
            #expect(NSPasteboard.general.string(forType: type) == "A\t\nB\t\"two\nlines\"")
        }
        shown.table.selectRowIndexes([2, 3], byExtendingSelection: false)
        #expect(shown.csv.grid.chosenText == "C\t\"say \"\"hi\"\"\"\nD\t\"a\tb\"")
    }

    /// A column put in, deleted or renamed is one step for ⌘Z, and the other columns keep their widths, there and back.
    @Test func aColumnChangesInOneStep() throws {
        let text = "a,b,c\n1,2,3\n4,5,6\n", usual = Metrics.popoverWidth / 2
        let changes: [(change: (Table) throws -> Void, text: String, titles: [String], widths: [CGFloat])] = [
            (
                { $0.csv.insertColumn("n", after: 0, named: "a") }, "a,n,b,c\n1,,2,3\n4,,5,6\n", ["a", "n", "b", "c"],
                [100, usual, 110, 120]
            ),
            ({ try $0.choose("Delete Column", column: 0) }, "b,c\n2,3\n5,6\n", ["b", "c"], [110, 120]),
            (
                { $0.csv.renameColumn(1, named: "b", to: "x, y") }, "a,\"x, y\",c\n1,2,3\n4,5,6\n", ["a", "x, y", "c"],
                [100, 110, 120]
            )
        ]
        for (change, after, titles, widths) in changes {
            let shown = Table(text)
            shown.setWidths([100, 110, 120])
            try change(shown)
            #expect(shown.editor.text == after && shown.titles == titles && shown.widths == widths)
            try #require(shown.table.undoManager).undo()
            #expect(shown.editor.text == text && shown.titles == ["a", "b", "c"], "one step from \(after)")
            #expect(shown.widths.suffix(2) == [110, 120])
        }
    }

    /// A long file's column, one change to a row, goes into the text as one: each of thousands took the editor longer
    /// than the text between them. What was chosen in the text stays chosen.
    @Test func aLongFilesColumnChangesAtOnce() throws {
        let lines = (0..<600).map { "\($0),é\($0 * 7)" }, text = "\u{FEFF}a,b\r\n" + lines.joined(separator: "\r\n")
        let shown = Table(text), rows = shown.csv.grid.rows, editor = shown.editor
        editor.select(editor.string.range(of: "500,é3500\r\n501"))
        shown.csv.insertColumn("n", after: 0, named: "a")
        #expect(editor.lastEdit?.count == 1)
        #expect(editor.string.substring(with: editor.selectedRange) == "500,,é3500\r\n501")
        #expect(
            shown.editor.text == "\u{FEFF}a,n,b\r\n"
                + lines.map { $0.replacing(",", with: ",,") }.joined(separator: "\r\n"))
        try #require(shown.table.undoManager).undo()
        #expect(shown.editor.text == text && shown.csv.grid.rows == rows)
        shown.table.selectRowIndexes(IndexSet(0..<600).filteredIndexSet { $0 != 5 }, byExtendingSelection: false)
        shown.table.onDelete()
        #expect(shown.editor.text == "\u{FEFF}a,b\r\n5,é35" && shown.csv.grid.rows == [["a", "b"], ["5", "é35"]])
    }

    /// The rows stay in order by the column they were sorted by, wherever that is now, until it is deleted.
    @Test func theOrderGoesWithItsColumn() throws {
        let shown = Table("a,b\n1,9\n2,8\n"), grid = shown.csv.grid
        shown.table.sortDescriptors = [NSSortDescriptor(key: "1", ascending: true)]
        shown.csv.insertColumn("n", after: 0, named: "a")
        #expect(shown.table.sortDescriptors.first?.key == "2" && grid.order == [2, 1])
        try shown.choose("Delete Column", column: 2)
        #expect(shown.table.sortDescriptors.isEmpty && grid.order == [1, 2])
        #expect(shown.editor.text == "a,n\n1,\n2,\n")
    }

    /// The widths kept for the next time the file opens are of the columns as they are now.
    @Test func keptWidthsGoWithTheirColumns() async throws {
        let shown = Table("a,b,c\n1,2,3\n"), usual = Metrics.popoverWidth / 2
        func kept() -> [CGFloat] {
            let next = RowsGrid(autosave: shown.table.autosaveName)
            next.show(shown.csv.grid.rows)
            return next.table.tableColumns.map(\.width)
        }
        shown.setWidths([100, 110, 120])
        shown.csv.insertColumn("n", after: 0, named: "a")
        #expect(try await waitFor { kept() == [100, usual, 110, 120] })
        try shown.choose("Delete Column", column: 0)
        #expect(try await waitFor { kept() == [usual, 110, 120] })
    }

    /// The last column can't be deleted, and a column that isn't where it was clicked, as the file changed while the
    /// user typed a name, isn't touched.
    @Test func onlyTheColumnClickedChanges() {
        let shown = Table("a,b\n1,2\n"), menu = NSMenu(), one = Table("a\n1\n")
        shown.csv.columnMenu(menu, 1)
        #expect(menu.items.map(\.title) == ["Rename…", "Insert Column", "Delete Column"])
        menu.removeAllItems()
        one.csv.columnMenu(menu, 0)
        #expect(menu.items.map(\.title) == ["Rename…", "Insert Column"])
        shown.editor.setText("new,a,b\n0,1,2\n")
        shown.csv.changed()
        shown.csv.renameColumn(1, named: "b", to: "x")
        #expect(shown.editor.text == "new,a,b\n0,1,2\n")
    }

    /// A row added from the menu is chosen and in view, at the end of a table longer than its window.
    @Test func aRowAddedIsChosenAndInView() throws {
        let shown = Table((["n,k"] + (1...60).map { "\($0),x" }).joined(separator: "\n")), table = shown.table
        let menu = try #require(table.menu)
        shown.csv.menuNeedsUpdate(menu)
        try Table.choose("Add Row", in: menu)
        #expect(table.selectedRowIndexes == [60] && table.rows(in: table.visibleRect).contains(60))
        #expect(shown.csv.count.stringValue == "61 rows" && shown.editor.text.hasSuffix("60,x\n,"))
    }
}
