import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// A CSV's table over its text, in a window that's never shown.
@MainActor struct Table {
    let editor: CodeEditor, csv: CSVGrid
    /// Kept, as a view only holds its window weakly.
    private static var windows: [NSWindow] = []
    var table: GridTable { csv.grid.table }

    init(_ text: String, name: String = "t.csv", editable: Bool = true) {
        _ = NSApplication.shared
        // A name of its own, so no widths or order are kept.
        let url = URL(fileURLWithPath: "/tmp/kelp-csv-\(UUID().uuidString)/\(name)")
        let editor = CodeEditor(text: text, url: url, editable: editable)
        let csv = CSVGrid(editor: editor, path: url.path)
        editor.onChange = { [weak csv] _ in csv?.changed() }   // as the file's tab does
        (self.editor, self.csv) = (editor, csv)
        Self.show(csv.view)
    }

    static func show(_ view: NSView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        windows.append(window)
    }

    /// Starts typing over the cell shown at `row`, without leaving it.
    static func typeOver(_ value: String?, in table: NSTableView, row: Int, column: Int) throws {
        _ = table.view(atColumn: column, row: row, makeIfNecessary: true)
        table.editColumn(column, row: row, with: nil, select: true)
        let field = try #require(table.window?.firstResponder as? NSTextView)
        let whole = NSRange(location: 0, length: field.string.utf16.count)
        if let value { field.insertText(value, replacementRange: whole) }
    }
}

extension OneAtATime {
    /// A cell typed over changes that cell in the file. Clicked in and out, it changes nothing, whatever the file's
    /// quotes and line breaks: the table wrote the whole file its own way.
    @Test func aCellTypedOverChangesOnlyThatCell() throws {
        let text = "\u{FEFF}\"name\";sold\r\n\"B\";10\r\n\r\n\"A\";9"
        let shown = Table(text)
        var changes = 0
        let tell = shown.editor.onChange
        shown.editor.onChange = {
            changes += 1
            tell?($0)
        }
        try Table.typeOver(nil, in: shown.table, row: 0, column: 0)
        shown.csv.commit()
        #expect(shown.editor.text == text && changes == 0, "clicked in and out")
        try Table.typeOver("C", in: shown.table, row: 1, column: 0)
        #expect(shown.editor.text == text)
        shown.csv.commit()
        #expect(shown.editor.text == text.replacingOccurrences(of: "A", with: "C") && changes == 1)
        #expect(shown.csv.grid.rows == [["name", "sold"], ["B", "10"], ["C", "9"]])
    }

    /// ⌘Z over the table takes back its last change, a deleted row too, and the table shows it.
    @Test func undoOverATableTakesItsChangeBack() throws {
        let text = "name,sold\nB,10\nA,9\n", shown = Table(text), grid = shown.csv.grid
        let undo = try #require(shown.table.undoManager)
        #expect(undo === shown.editor.textView.undoManager)
        shown.table.selectRowIndexes([0], byExtendingSelection: false)
        shown.table.onDelete()
        #expect(shown.editor.text == "name,sold\nA,9\n" && grid.rows.count == 2)
        undo.undo()
        #expect(shown.editor.text == text)
        #expect(grid.rows == [["name", "sold"], ["B", "10"], ["A", "9"]] && shown.table.numberOfRows == 2)
    }

    /// The text changed elsewhere while a cell is typed in: the typing goes on, and lands in its row where that is
    /// now, with the rest of the new text kept. A row that was changed too, as by a new column, keeps the new text.
    @Test(arguments: [
        ("name,sold\nNew,1\nB,10\nA,8\n", "name,sold\nNew,1\nB,11\nA,8\n"),
        ("name,sold,town\nB,10,Oslo\nA,9,Rome\n", "name,sold,town\nB,10,Oslo\nA,9,Rome\n")
    ])
    func typingInACellOutlivesAChangeElsewhere(new: String, left: String) async throws {
        let shown = Table("name,sold\nB,10\nA,9\n"), grid = shown.csv.grid
        try Table.typeOver("11", in: shown.table, row: 0, column: 1)
        shown.editor.setText(new)   // the agent, which tells no `onChange`
        shown.csv.changed()
        #expect(grid.isTyping && grid.rows == [["name", "sold"], ["B", "10"], ["A", "9"]], "drawn under the typing")
        shown.csv.commit()
        #expect(shown.editor.text == left)
        let rows = left.split(separator: "\n").map { $0.split(separator: ",").map(String.init) }
        #expect(try await waitFor { grid.rows == rows })
    }

    /// A sorted table whose columns an agent changes leaves the keys where the user types, in the chat say.
    @Test func newColumnsTakeNoKeys() throws {
        let shown = Table("name,sold\nB,10\nA,9\n"), chat = NSTextField(string: "")
        shown.table.sortDescriptors = [NSSortDescriptor(key: "1", ascending: true)]
        shown.csv.view.addSubview(chat)
        let window = try #require(shown.table.window)
        #expect(window.makeFirstResponder(chat))
        let keys = try #require(window.firstResponder as? NSTextView)
        for text in ["name\nB\nA\n", "name,sold,town\nB,10,Oslo\nA,9,Rome\n"] {
            shown.editor.setText(text)
            shown.csv.changed()
            #expect(shown.table.tableColumns.count == text.prefix { $0 != "\n" }.split(separator: ",").count)
            #expect(window.firstResponder === keys)
        }
    }

    /// A file that's only read shows as a table that is: a cell takes no typing, and no row comes or goes. What was
    /// typed there showed in the table and was never saved.
    @Test func aCSVThatIsOnlyReadTakesNoChanges() async throws {
        let text = "name,sold\nB,10\n", shown = Table(text, editable: false), grid = shown.csv.grid
        await shown.csv.reading?.value
        #expect(grid.rows == [["name", "sold"], ["B", "10"]])
        let cell = grid.tableView(shown.table, viewFor: shown.table.tableColumns[0], row: 0) as? NSTableCellView
        #expect(cell?.textField?.isEditable == false)
        let menu = try #require(shown.table.menu)
        shown.csv.menuNeedsUpdate(menu)
        #expect(menu.items.isEmpty)
        shown.table.selectRowIndexes([0], byExtendingSelection: false)
        shown.table.onDelete()
        #expect(grid.rows.count == 2 && shown.editor.text == text)
    }

    /// Cells past the names have columns of their own, and a separator at a row's end makes none.
    @Test(arguments: [
        ("a,b\n1,2,3\n", ["a", "b", ""]), ("a,b\n1,2,\n", ["a", "b"]), ("a,a\n1,2\n", ["a", "a"]),
        ("a,b\n1\n", ["a", "b"])
    ])
    func everyCellOfACSVHasAColumn(text: String, titles: [String]) {
        #expect(Table(text).table.tableColumns.map(\.title) == titles)
    }

    /// Numbers sort as numbers and before words; empty cells stay last either way.
    @Test(arguments: [
        (["10", "", "9", "word", "nan", "007"], ["007", "9", "10", "nan", "word", ""]),
        (["b", "", "a10", "a9"], ["a9", "a10", "b", ""])
    ])
    func aCSVsColumnSortsAsItReads(cells: [String], sorted: [String]) {
        let shown = Table((["n,k"] + cells.map { $0 + ",x" }).joined(separator: "\n")), grid = shown.csv.grid
        for ascending in [true, false] {
            shown.table.sortDescriptors = [NSSortDescriptor(key: "0", ascending: ascending)]
            let words = sorted.filter { !$0.isEmpty }
            #expect(grid.order.map { grid.rows[$0][0] } == (ascending ? words : words.reversed()) + [""])
        }
    }

    /// The rows on screen stay and are filled again when the file changes elsewhere or a row goes: making them anew
    /// took most of the time a short table's change did. None stays chosen, as the next ⌫ would delete another row.
    @Test func aChangedCSVKeepsTheRowsOnScreen() throws {
        let shown = Table("name,sold\nB,10\nA,9\n"), table = shown.table
        let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
        func first() -> String? {
            (table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
        }
        table.selectRowIndexes([1], byExtendingSelection: false)
        shown.editor.setText("name,sold\nC,many\nB,10\nA,9\n")
        shown.csv.changed()
        #expect(first() == "C" && table.numberOfRows == 3 && table.selectedRowIndexes.isEmpty)
        #expect(table.tableColumns[1].headerCell.alignment == .left)
        table.selectRowIndexes([0], byExtendingSelection: false)
        table.onDelete()
        #expect(first() == "B" && table.numberOfRows == 2 && table.selectedRowIndexes.isEmpty)
        #expect(table.rowView(atRow: 0, makeIfNecessary: false) === row)
    }

    /// Deleting rows moves none of the others, one just typed in either, whose new value has another place in the
    /// order.
    @Test func otherRowsStayWhenSomeAreDeleted() throws {
        let shown = Table("name,sold\nC,3\nB,2\nD,4\nA,1\n"), grid = shown.csv.grid
        shown.table.sortDescriptors = [NSSortDescriptor(key: "1", ascending: true)]
        try Table.typeOver("9", in: shown.table, row: 0, column: 1)
        shown.csv.commit()
        shown.table.selectRowIndexes([1, 3], byExtendingSelection: false)
        shown.table.onDelete()
        #expect(shown.editor.text == "name,sold\nC,3\nA,9\n" && grid.order == [2, 1])
    }
}

extension AppOfItsOwn {
    private func opened(_ name: String, _ text: String, in rig: AppRig) async throws -> FileTab {
        try rig.write(name, text)
        let tab = FileTab(uri: TabURI.file(rig.workspace.path + "/" + name), app: rig.app)
        await tab.loading?.value
        Table.show(tab.view)
        return tab
    }

    /// An agent's version of an open CSV shows in its table, and a cell changed after it keeps what the agent wrote.
    /// The table stayed on the old rows and wrote them all over the new ones.
    @Test func anAgentsVersionOfACSVShowsInItsTable() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("parks.csv", "name,visits\nMill Pond,7\n", in: rig)
        let grid = try #require(tab.csv?.grid)
        #expect(try await waitFor { rig.app.latest(FileEvent.self, tab.path) != nil })
        try rig.write("parks.csv", "name,visits\nMill Pond,8\nOak Hill,3\n")
        #expect(try await waitFor(10) { grid.rows == [["name", "visits"], ["Mill Pond", "8"], ["Oak Hill", "3"]] })
        try Table.typeOver("Mill Lake", in: grid.table, row: 0, column: 0)
        #expect(grid.isTyping)
        #expect(await tab.save(), "⌘S takes what is being typed")
        let saved = try String(contentsOfFile: tab.path, encoding: .utf8)
        #expect(saved == "name,visits\nMill Lake,8\nOak Hill,3\n")
    }

    /// Trim trailing whitespace on save leaves a table's lines alone: a tab at a line's end is an empty cell.
    @Test func savingATableTrimsNoCells() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.settings.set(SettingKeys.trimTrailingWhitespace, true)
        rig.app.settings.set(SettingKeys.insertFinalNewline, true)
        let tab = try await opened("parks.tsv", "name\tnote\r\nMill Pond\t\r\nOak Hill\tx\r\n", in: rig)
        let csv = try #require(tab.csv)
        try Table.typeOver("y", in: csv.grid.table, row: 1, column: 1)
        #expect(await tab.save())
        let saved = try String(contentsOfFile: tab.path, encoding: .utf8)
        #expect(saved == "name\tnote\r\nMill Pond\t\r\nOak Hill\ty\r\n")
    }
}
