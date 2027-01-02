import AppKit
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

extension Table {
    /// Opens ⌘F over the table and looks for `words`.
    func find(_ words: String) throws -> FindCard {
        csv.find(.showFindPanel)
        let card = try #require(csv.view.allSubviews(of: FindCard.self).first)
        card.begin(words)
        return card
    }

    /// The marks in a cell shown, left to right.
    fileprivate func marks(row: Int, column: Int) throws -> [NSColor] {
        let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView
        let text = try #require(cell?.textField).attributedStringValue
        var marks: [NSColor] = []
        text.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: text.length)) { color, _, _ in
            if let color = color as? NSColor { marks.append(color) }
        }
        return marks
    }
}

@Test(arguments: [("mill", "Mill, windMILL", [0, 10]), ("aa", "aaa", [0]), ("x", "", []), ("é", "É e", [0])])
func wordsAreFoundInACellInAnyCase(words: String, cell: String, at: [Int]) {
    #expect(RowsMatch.ranges(of: words, in: cell).map(\.location) == at)
}

/// The names aren't looked through, and a file full of matches gives no more than the find keeps.
@Test func matchesComeInTheOrderShown() async {
    let rows = [["ab", "b"], ["b", "ab"], ["x", "bb"]]
    let found = await RowsMatch.all(of: "b", in: rows, order: [2, 1])
    #expect(found.map(\.row) == [2, 2, 1, 1] && found.map(\.shown) == [0, 0, 1, 1])
    #expect(found.map(\.column) == [1, 1, 0, 1] && found.map(\.range.location) == [0, 1, 0, 1])
    let many = await RowsMatch.all(
        of: "a", in: [["n"], [String(repeating: "a", count: RowsMatch.most + 1)]], order: [1])
    #expect(many.count == RowsMatch.most)
}

extension OneAtATime {
    /// ⌘F steps through the matches as the rows are shown, across and then down and round, choosing each one's row. All
    /// the rows stay. Sorted, it is at the same match, wherever that is now.
    @Test func findStepsThroughATablesCells() async throws {
        let shown = Table("mill,note\nMill,a mill\nOak,none\nWindmill,x\n"), card = try shown.find("MILL")
        #expect(try await waitFor { card.total == 3 && card.selected == 0 })
        #expect(shown.table.selectedRowIndexes == [0])
        for (index, row, next) in [(1, 0, true), (2, 2, true), (0, 0, true), (2, 2, false)] {
            card.onStep?(next)
            #expect(card.selected == index && shown.table.selectedRowIndexes == [row])
        }
        #expect(shown.table.numberOfRows == 3)
        shown.table.sortDescriptors = [NSSortDescriptor(key: "0", ascending: false)]
        #expect(try await waitFor { card.selected == 0 }, "Windmill comes first")
        card.onStep?(true)
        #expect(card.selected == 1 && shown.table.selectedRowIndexes == [2])
        card.begin("pond")
        #expect(try await waitFor { card.total == 0 })
    }

    /// Every match is marked in its cell, the one stepped to more strongly. Closing the card takes the marks off and
    /// gives the table the keys; opened again, it finds what it was closed with.
    @Test func matchesAreMarkedInTheirCells() async throws {
        let shown = Table("name,note\nMill,mill mill\nOak,x\n"), card = try shown.find("mill")
        #expect(try await waitFor { card.total == 3 && card.selected == 0 })
        #expect(try shown.marks(row: 0, column: 0) == [.findHighlightColor])
        #expect(try shown.marks(row: 0, column: 1) == [.foundMatch, .foundMatch])
        card.onStep?(true)
        #expect(try shown.marks(row: 0, column: 0) == [.foundMatch])
        #expect(try shown.marks(row: 0, column: 1) == [.findHighlightColor, .foundMatch])
        #expect(try shown.marks(row: 1, column: 0) == [])
        card.close()
        #expect(try shown.marks(row: 0, column: 0) == [] && shown.marks(row: 0, column: 1) == [])
        #expect(shown.table.window?.firstResponder === shown.table)
        shown.csv.find(.next)
        #expect(try await waitFor { !card.isHidden && card.total == 3 && card.selected == 0 })
    }

    /// A cell typed over, a row deleted and a file changed elsewhere are looked through again. A match typed over is
    /// gone, and the next one is the one after it. The cell typed in has its marks back once it is left.
    @Test func findFollowsWhatTheTableHas() async throws {
        let shown = Table("name,note\nOak,mill\nMill,a mill\nx,y\n"), card = try shown.find("mill")
        #expect(try await waitFor { card.total == 3 && card.selected == 0 })
        card.onStep?(true)
        try Table.typeOver("Pond", in: shown.table, row: 1, column: 0)
        shown.csv.commit()
        #expect(try await waitFor { card.total == 2 && card.selected == -1 })
        card.onStep?(true)
        #expect(card.selected == 1 && shown.table.selectedRowIndexes == [1])
        try Table.typeOver(nil, in: shown.table, row: 0, column: 1)
        shown.csv.commit()
        #expect(try await waitFor { try shown.marks(row: 0, column: 1) == [.foundMatch] }, "clicked in and out")
        shown.table.selectRowIndexes([0], byExtendingSelection: false)
        shown.table.onDelete()
        #expect(try await waitFor { card.total == 1 })
        shown.editor.setText("name,note\nmill,mill\nMill,a mill\n")
        shown.csv.changed()
        #expect(try await waitFor { card.total == 4 })
    }

    /// ⌘F with a cell typed in keeps the typing and looks through the table: the menu's item would go to the cell's own
    /// editor, which has no find.
    @Test func findOpensWhileACellIsTypedIn() throws {
        let shown = Table("name\nMill\n")
        try Table.typeOver("Oak", in: shown.table, row: 0, column: 0)
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        #expect(shown.csv.view.performKeyEquivalent(with: key))
        let card = try #require(shown.csv.view.allSubviews(of: FindCard.self).first)
        #expect(card.field.currentEditor() != nil && shown.editor.text == "name\nOak\n")
    }

    /// The text has a find of its own: with the switch on Text the table's doesn't open, and the text has the keys.
    @Test func findOverTheTextIsTheEditors() {
        let shown = Table("name\nMill\n")
        shown.csv.modes.selectedSegment = 1
        shown.csv.modeChosen()
        shown.csv.find(.showFindPanel)
        #expect(shown.csv.view.allSubviews(of: FindCard.self).isEmpty)
        #expect(shown.csv.view.window?.firstResponder === shown.editor.textView)
        shown.csv.modes.selectedSegment = 0
        shown.csv.modeChosen()
        #expect(shown.csv.view.window?.firstResponder === shown.table)
    }
}

extension AppOfItsOwn {
    /// The bar under a CSV says how many rows it has while the table shows, and the tab gives the table the keys.
    @Test func theBarSaysHowManyRowsACSVHas() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        try rig.write("parks.csv", "name,visits\nMill Pond,7\n\nOak Hill,3\n")
        let tab = FileTab(uri: TabURI.file(rig.workspace.path + "/parks.csv"), app: rig.app)
        await tab.loading?.value
        Table.show(tab.view)
        let csv = try #require(tab.csv), bar = try #require(tab.statusBar)
        #expect(bar.facts.arrangedSubviews.first === csv.count && !bar.facts.isHidden)
        #expect(csv.count.stringValue == "2 rows")
        tab.focus()
        #expect(tab.view.window?.firstResponder === csv.grid.table)
        csv.grid.table.selectRowIndexes([0], byExtendingSelection: false)
        csv.grid.table.onDelete()
        #expect(csv.count.stringValue == "1 row")
        csv.modes.selectedSegment = 1
        csv.modeChosen()
        #expect(bar.facts.isHidden)
    }
}
