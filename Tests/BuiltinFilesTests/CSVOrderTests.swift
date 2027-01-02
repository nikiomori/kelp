import AppKit
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// More rows than are sorted at once: their order is found off the main thread.
private let many = RowsOrder.few + 500

private func text(_ lines: [String]) -> String { "name,at\n" + lines.joined(separator: "\n") + "\n" }

extension Table {
    /// The first column's cells in the order shown.
    fileprivate var names: [String] { csv.grid.order.map { csv.grid.rows[$0][0] } }

    fileprivate func sort(by column: Int, up: Bool = true) {
        table.sortDescriptors = [NSSortDescriptor(key: String(column), ascending: up)]
    }

    /// Waits until no order is on its way.
    fileprivate func sorted() async { while let sorting = csv.grid.sorting { await sorting.task.value } }

    /// Changes the file as an agent does.
    fileprivate func write(_ text: String) {
        editor.setText(text)
        csv.changed()
    }

    /// The menu of a right click on the row shown at `row`.
    fileprivate func menu(row: Int) throws -> NSMenu {
        let cell = table.frameOfCell(atColumn: 0, row: row)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: table.convert(NSPoint(x: cell.midX, y: cell.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: table.window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(table.menu(for: event))
        csv.menuNeedsUpdate(menu)
        return menu
    }
}

extension OneAtATime {
    /// A long column's rows stay as they are until its order is found, off the main thread. It held the window for most
    /// of a second. From then on a row deleted, or one an agent wrote, is in its place at once.
    @Test func aLongColumnSortsOffTheMainThread() async {
        let words = (0..<many).map { "w\($0)" }, file = text((0..<many).map { "w\($0 * 7 % many),x" })
        let shown = Table(file), grid = shown.csv.grid
        shown.sort(by: 0)
        #expect(grid.order == Array(1...many))
        await shown.sorted()
        #expect(shown.names == words)
        shown.table.selectRowIndexes([3], byExtendingSelection: false)
        shown.table.onDelete()
        #expect(shown.names == words.filter { $0 != "w3" } && grid.sorting == nil)
        shown.write(file + "w3.5,x\nw1,y\n")
        let now = words.flatMap { $0 == "w1" ? ["w1", "w1"] : $0 == "w3" ? ["w3", "w3.5"] : [$0] }
        #expect(shown.names == now && grid.sorting == nil)
        #expect(grid.rows[grid.order[1]][1] == "x" && grid.rows[grid.order[2]][1] == "y", "the file's order for a tie")
        shown.sort(by: 0, up: false)
        #expect(shown.names == now.reversed() && grid.sorting == nil)
    }

    /// Rows an agent puts in, too many to be sorted at once, come last until they are. No other row moves before that,
    /// nor when some are deleted meanwhile: the table showed the file's order in between. The one chosen stays chosen.
    @Test func rowsStayWhereTheyAreUntilSorted() async {
        let lines = (0..<many).map { "w\($0 * 7 % many),0" }, new = (0..<many).map { "x\($0)" },
            shown = Table(text(lines))
        shown.sort(by: 0, up: false)
        await shown.sorted()
        var names = shown.names + new
        shown.write(text(new.map { $0 + ",0" } + lines))
        #expect(shown.names == names)
        shown.table.selectRowIndexes([1, many], byExtendingSelection: false)
        shown.table.onDelete()
        names = names.filter { $0 != "w\(many - 2)" && $0 != "x0" }
        #expect(shown.names == names && shown.csv.grid.sorting != nil)
        shown.table.selectRowIndexes([5], byExtendingSelection: false)
        await shown.sorted()
        #expect(shown.names == names.suffix(many - 1).reversed() + names.prefix(many - 1))
        #expect(shown.table.selectedRowIndexes.map { shown.names[$0] } == [names[5]])
    }

    /// The row chosen while an order is on its way is in view once the rows have moved, if it was before.
    @Test(arguments: [(0, true), (many / 2, false)]) func theRowChosenStaysInView(row: Int, isInView: Bool) async {
        let shown = Table(text((0..<many).map { "w\($0),\(many - $0)" })), table = shown.table
        shown.sort(by: 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        await shown.sorted()
        #expect(table.selectedRowIndexes == [many - 1 - row])
        #expect(table.rows(in: table.visibleRect).contains(isInView ? many - 1 - row : 0))
    }

    /// The rows of a tie are as the file has them once it is written, however long the order took, and only a click on
    /// a head keeps them as they are shown. Else they changed places with the next row that came, wherever that went.
    @Test func tiesAreAsInTheFileOnceItIsWritten() async {
        var cells = (0..<many).map { $0 % 5 }
        let file = { (cells: [Int]) in text(cells.enumerated().map { "w\($0 * 7 % many),\($1)" }) }
        let shown = Table(file(cells)), grid = shown.csv.grid
        shown.sort(by: 0)
        await shown.sorted()
        let byName = grid.order
        shown.sort(by: 1)
        let byBoth = (0..<5).flatMap { cell in byName.filter { cells[$0 - 1] == cell } }
        #expect(grid.order == byBoth)
        cells += (0..<2 * many).map { $0 / 2 + 5 }
        shown.write(file(cells))
        #expect(grid.sorting != nil)
        await shown.sorted()
        let order = cells.indices.sorted { (cells[$0], $0) < (cells[$1], $1) }.map { $0 + 1 }
        #expect(grid.order == order)
        shown.write(file(cells + [-1]))
        #expect(grid.order == [cells.count + 1] + order)
    }

    /// A file written again before its order is found, as a program's log is, is sorted all the same. So it is by
    /// another column chosen meanwhile, and by that one alone.
    @Test func aCSVWrittenAgainAndAgainIsSorted() async throws {
        let shown = Table("name,at\n"), grid = shown.csv.grid
        var lines = (0..<many).map { "w\(many - $0),\($0 * 7 % many)" }
        shown.write(text(lines))
        shown.sort(by: 0)
        let first = try #require(grid.sorting).task
        for more in 1...3 {
            lines.append("w\(many + more),-\(more)")
            shown.write(text(lines))
            #expect(grid.sorting?.task == first, "not started over")
        }
        await first.value
        #expect(shown.names == (1...many + 3).map { "w\($0)" } && grid.sorting == nil)
        shown.write(text(lines.map { "new " + $0 }))
        let second = try #require(grid.sorting).task
        shown.sort(by: 1, up: false)
        await second.value
        await shown.sorted()
        #expect(grid.order.map { Int(grid.rows[$0][1]) } == (-3..<many).reversed())
    }

    /// An order found while a cell is typed in waits until it is left, Esc too, and over Tab for the next cell. What
    /// was typed is in its own row.
    @Test(arguments: ["insertNewline:", "cancelOperation:", "insertTab:"])
    func rowsDontMoveUnderACellTypedIn(leftBy key: String) async throws {
        let shown = Table(text((0..<many).map { "w\($0),\(many - $0)" })), grid = shown.csv.grid
        shown.sort(by: 1)
        let sorting = try #require(grid.sorting).task
        try Table.typeOver("mine", in: shown.table, row: 0, column: 0)
        await sorting.value
        #expect(grid.isTyping && grid.order == Array(1...many))
        try #require(shown.table.window?.firstResponder as? NSTextView).doCommand(by: NSSelectorFromString(key))
        if key == "insertTab:" {
            for _ in 0..<5 { await Task.yield() }
            #expect(grid.isTyping && grid.order == Array(1...many))
            shown.csv.commit()
        }
        #expect(try await waitFor { grid.order == (1...many).reversed() })
        #expect(grid.rows[1] == [key == "cancelOperation:" ? "w0" : "mine", "\(many)"])
    }

    /// Delete Row in an open menu takes the row it was opened on, though the rows find their places meanwhile. When an
    /// agent's version of the file has another row there, none goes.
    @Test func aRowsMenuDeletesTheRowItWasOpenedOn() async throws {
        let lines = (0..<many).map { "w\($0 * 7 % many),\($0)" }, shown = Table(text(lines))
        shown.sort(by: 0)
        var menu = try shown.menu(row: 3)
        await shown.sorted()
        try Table.choose("Delete Row", in: menu)
        #expect(shown.names == (0..<many).map { "w\($0)" }.filter { $0 != "w21" })
        menu = try shown.menu(row: 3)
        shown.write(text(["first,0"] + lines))
        try Table.choose("Delete Row", in: menu)
        #expect(shown.editor.text == text(["first,0"] + lines))
    }

    /// A long table that opens sorted, as it was left, stays blank until its order is found: it doesn't show twice, nor
    /// when the file is written meanwhile. What ⌘F looks for by then is gone to once it shows.
    @Test func aLongTableLeftSortedShowsOnce() async throws {
        let shown = Table("name,at\n"), lines = (1...many).map { "w\(many + 1 - $0),0" }
        shown.sort(by: 0)
        for lines in [lines, lines + ["w0,0"]] {
            shown.write(text(lines))
            #expect(shown.table.numberOfRows == 0)
        }
        let card = try shown.find("w7")
        #expect(try await waitFor { card.total >= 0 })
        await shown.sorted()
        #expect(shown.table.numberOfRows == many + 1 && shown.names == (0...many).map { "w\($0)" })
        #expect(try await waitFor { card.selected == 0 })
        #expect(shown.table.selectedRowIndexes == [7])
    }

    /// A table that opens sorted and is written anew all the time, with too many other values each time to sort them at
    /// once, shows its rows when the first order is there, though it's of no use by then. It stayed blank.
    @Test func aTableWrittenAnewAllTheTimeShows() async throws {
        let shown = Table("name,at\n")
        let file = { (new: String) in text((0..<many).map { "\(new) w\(many - $0),0" }) }
        shown.sort(by: 0)
        shown.write(file("a"))
        let first = try #require(shown.csv.grid.sorting).task
        shown.write(file("b"))
        #expect(shown.table.numberOfRows == 0)
        await first.value
        #expect(shown.names == (1...many).reversed().map { "b w\($0)" } && shown.table.numberOfRows == many)
        await shown.sorted()
        #expect(shown.names == (1...many).map { "b w\($0)" })
    }

    /// A row added while the table is still blank is chosen and in view at its end, there and once the rows are sorted.
    @Test func aRowAddedToABlankTableStaysInView() async throws {
        let shown = Table("name,at\n"), table = shown.table, menu = try #require(table.menu)
        shown.sort(by: 0)
        shown.write(text((0..<many).map { "w\(many - $0),0" }))
        shown.csv.menuNeedsUpdate(menu)
        try Table.choose("Add Row", in: menu)
        for sorted in [false, true] {
            if sorted { await shown.sorted() }
            #expect(shown.names.first == (sorted ? "w1" : "w\(many)") && shown.names.last?.isEmpty == true)
            #expect(table.selectedRowIndexes == [many] && table.rows(in: table.visibleRect).contains(many))
        }
    }

    /// A long file that is only read says it is being read until its rows show, by a head clicked meanwhile too. When
    /// it is written anew, its rows show before they are sorted.
    @Test func aFileOnlyReadIsReadyOnceSorted() async {
        let shown = Table(text((0..<many).map { "w\($0 * 7 % many),\($0)" }), editable: false), grid = shown.csv.grid
        shown.sort(by: 0)
        while grid.sorting == nil { await Task.yield() }
        shown.sort(by: 1, up: false)
        await shown.csv.reading?.value
        #expect(grid.sorting == nil && grid.order == (1...many).reversed())
        shown.write(text((0..<many).map { "w,new \($0)" }))
        await shown.csv.reading?.value
        #expect(grid.sorting != nil && grid.order == (1...many).reversed())
    }

    /// A column put in while the order by a later one is on its way starts that over once, with the column where it is
    /// now.
    @Test func aColumnPutInMeanwhileCostsOneSearch() async throws {
        let shown = Table("a,b,c\n" + (0..<many).map { "\($0),w\(many - $0),c\($0)\n" }.joined()), grid = shown.csv.grid
        shown.sort(by: 1)
        shown.csv.insertColumn("n", after: 0, named: "a")
        await grid.sorting?.task.value
        #expect(grid.sorting == nil && grid.order == (1...many).reversed())
    }
}

/// A long column is in the order a short one would be: numbers, then words, empty cells last, and the rows of a tie as
/// they were. New values find their places among those it knows.
@Test func aLongColumnIsInOrder() async throws {
    let kinds: [(Int) -> String] = [
        { "\($0 * 7919 % 9973)" }, { "tide \($0 * 31 % 977)" }, { "Harbor \($0)" }, { _ in "" }, { "é\($0 % 50)" },
        { "0\($0 % 90).0" }, { "harbor \($0)" }, { "ferry-\($0 % 7) \($0)" }
    ]
    let cells = (0..<20_000).map { kinds[$0 % kinds.count]($0) }
    var order = await RowsOrder().placing(cells.suffix(9000)).placing(cells.filter { $0 != "Harbor 2" })
    for ascending in [true, false] {
        var rows = Array(cells.indices)
        #expect(order.sort(&rows, by: cells, ascending: ascending))
        #expect(rows.sorted() == Array(cells.indices))
        for (row, next) in zip(rows, rows.dropFirst()) {
            let (a, b) = ascending ? (row, next) : (next, row)
            let isRight =
                switch (Double(cells[a]), Double(cells[b])) {
                case _ where cells[next].isEmpty: !cells[row].isEmpty || row < next
                case _ where cells[row].isEmpty: false
                case (let one?, let other?): one < other || one == other && row < next
                case (nil, nil):
                    cells[a] == cells[b]
                        ? row < next : cells[a].localizedStandardCompare(cells[b]) == .orderedAscending
                case (let one, _): one != nil
                }
            try #require(isRight, "\(cells[row]) before \(cells[next]), \(ascending)")
        }
    }
    var untouched = [2, 1, 0], none = RowsOrder()
    #expect(!none.sort(&untouched, by: cells, ascending: true) && untouched == [2, 1, 0], "too many are new")
}

/// A column whose values are all others with each write, as a score's are, doesn't keep every one it ever had: each
/// write took longer than the one before.
@Test func valuesThatWentAreForgotten() async {
    var order = RowsOrder()
    for write in 0..<20 {
        var rows = Array(0..<500)
        #expect(order.sort(&rows, by: rows.map { "\(write) \($0)" }, ascending: false) && rows == (0..<500).reversed())
    }
    #expect(order.places.count < 5000)
    #expect(await order.placing(["a", ""]).places == ["a": 0])
}
