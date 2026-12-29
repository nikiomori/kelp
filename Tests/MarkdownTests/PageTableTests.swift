import Foundation
import Testing

@testable import Markdown

/// A text with the table its caret (`‸`) is in open, as on the page while it's typed in, in a file whose lines end with
/// `lineBreak`.
private struct Open {
    var text: String, selection: NSRange, typing: [PageMap.Style]?, edited: NSRange?
    let lineBreak: String

    init(_ marked: String, _ lineBreak: String = "\n") {
        self.lineBreak = lineBreak
        let parts = marked.ended(lineBreak).components(separatedBy: "‸")
        text = parts.joined()
        selection = NSRange(location: parts[0].utf16.count, length: parts.count > 2 ? parts[1].utf16.count : 0)
    }

    var map: PageMap {
        let map = PageMap(text), row = map.rows[map.row(at: selection.location)]
        return map.opening(row, in: text, edited: edited)?.map ?? map
    }
    var writer: PageWriter { PageWriter(text, map) }

    /// The edit made, or what the text view does itself: `words` in place of the selection.
    mutating func make(_ edit: PageWriter.Edit?, else words: String? = nil) {
        let edit = edit?.ended(lineBreak)
        let range = edit?.range ?? selection
        guard let new = edit?.text ?? words else { return }
        text = (text as NSString).replacingCharacters(in: range, with: new)
        edited = NSRange(location: range.location, length: new.utf16.count)
        selection = edit?.selection ?? NSRange(location: range.location + new.utf16.count, length: 0)
        typing = edit?.typing
    }

    var marked: String {
        let string = NSMutableString(string: text)
        if selection.length > 0 { string.insert("‸", at: NSMaxRange(selection)) }
        string.insert("‸", at: selection.location)
        return (string as String).plain(lineBreak)
    }
}

/// Keys typed one after another in the cell the caret is in.
private func typed(_ keys: String, in marked: String, _ lineBreak: String) -> String {
    var page = Open(marked, lineBreak)
    for key in keys {
        let writer = page.writer, caret = page.selection.location
        switch key {
        case "↩": page.make(writer.newline(at: caret))
        case "⇥": page.make(writer.indent(page.selection, out: false))
        case "⇤": page.make(writer.indent(page.selection, out: true))
        case "ⓑ": page.make(writer.toggle(.bold, page.selection, typing: page.typing))
        case "ⓒ": page.make(writer.toggle(.code, page.selection, typing: page.typing))
        case "⌫" where page.selection.length > 0: page.make(writer.delete(page.selection), else: "")
        case "⌫":
            let edit = writer.backspace(at: caret)
            if edit == nil { page.selection = NSRange(location: caret - 1, length: 1) }
            page.make(edit, else: "")
        default: page.make(writer.type(String(key), at: caret, typing: page.typing), else: String(key))
        }
    }
    return page.marked
}

@Test(
    "What a table's cells show",
    arguments: [
        ("| Part | Who |\n|---|---|\n| Copy | Anna |", [["Part", "Who"], ["Copy", "Anna"]]),
        ("| Part  | Who |\n| :---- | --: |\n|       | Anna|\n|| x |", [["Part", "Who"], ["", "Anna"], ["", "x"]]),
        ("Part | Who\n--- | ---\nCopy | Anna", [["Part", "Who"], ["Copy", "Anna"]]),
        ("| A |\n|---|", [["A"]]),
        // Marks aren't shown, and what would start a list or a heading is a character.
        (
            "| **A** | `b` |\n|---|---|\n| [c](d) | \\*e |\n| # f | - g |",
            [["A", "b"], ["c", "*e"], ["# f", "- g"]]
        ),
        // A bar in a cell has a backslash, in code too.
        ("| a \\| b | `c \\| d` |\n|---|---|\n| e | f |", [["a | b", "c | d"], ["e", "f"]]),
        // A row with too few cells, and one with too many.
        ("| A | B |\n|---|---|\n| a |\n| a | b | c |", [["A", "B"], ["a"], ["a", "b"]]),
        // In a quote and in an item.
        ("> | A | B |\n> |---|---|\n> | a | b |", [["A", "B"], ["a", "b"]]),
        ("- | A | B |\n  |---|---|\n  | a | b |", [["A", "B"], ["a", "b"]])
    ])
func cellsShow(text: String, cells: [[String]]) throws {
    let map = Open("‸" + text).map, table = try #require(map.table), string = text as NSString
    #expect(
        table.rows.map { row in
            row.map { cell in
                (cell.words.location..<NSMaxRange(cell.words)).filter { !map.isHidden($0) }
                    .map { string.substring(with: NSRange(location: $0, length: 1)) }.joined()
            }
        } == cells)
    // Nothing shows but the words, the character each cell ends at and the break of each row's line.
    let words = Set(table.cells.flatMap { $0.words.location..<NSMaxRange($0.words) })
    let shown = (table.range.location..<NSMaxRange(table.range)).filter {
        !map.isHidden($0) && !words.contains($0) && !table.ends.contains($0)
    }
    #expect(shown.map { string.character(at: $0) } == Array(repeating: 10, count: cells.count - 1))
}

@Test(
    "Keys in a cell",
    arguments: [
        ("| A | B |\n|---|---|\n| a‸ | b |", "nd so", "| A | B |\n|---|---|\n| and so‸ | b |"),
        ("| A | B |\n|---|---|\n| ‸  | b |", "x y", "| A | B |\n|---|---|\n| x y‸  | b |"),
        ("| A | B |\n|---|---|\n|‸| b |", "x", "| A | B |\n|---|---|\n|x‸| b |"),
        // Marks at a cell's start are characters, a bar can't end the cell.
        ("| A | B |\n|---|---|\n| ‸ | b |", "# - |", "| A | B |\n|---|---|\n| # - \\|‸ | b |"),
        // Styles, on what's typed next and on what's selected.
        ("| A | B |\n|---|---|\n| a‸ | b |", " ⓑx yⓑ z", "| A | B |\n|---|---|\n| a **x y** z‸ | b |"),
        ("| A | B |\n|---|---|\n| ‸a \\| c‸ | b |", "ⓒ", "| A | B |\n|---|---|\n| ‸`a \\| c‸` | b |"),
        ("| A | B |\n|---|---|\n| ‸a | b‸ |", "ⓑ", "| A | B |\n|---|---|\n| ‸**a** | **b‸** |"),
        // ⌫ stays in the cell, and takes an escaped bar with its backslash.
        ("| A | B |\n|---|---|\n| a | xy‸ |", "⌫⌫⌫⌫", "| A | B |\n|---|---|\n| a | ‸ |"),
        ("| A | B |\n|---|---|\n| a | x\\|‸ |", "⌫", "| A | B |\n|---|---|\n| a | x‸ |"),
        ("| A | B |\n|---|---|\n| a‸a | b‸b |\n| c | d |", "⌫", "| A | B |\n|---|---|\n| a‸ | b |\n| c | d |"),
        // Tab and Return.
        ("| A‸ | B |\n|---|---|\n| a | b |", "⇥⇥", "| A | B |\n|---|---|\n| a‸ | b |"),
        ("| A | B |\n|---|---|\n| a‸ | b |", "⇤⇤⇤", "| A‸ | B |\n|---|---|\n| a | b |"),
        ("| A | B |\n|---|---|\n| a | b‸ |", "⇥c", "| A | B |\n|---|---|\n| a | b |\n| c‸  |   |"),
        // The columns lined up in the text stay so, and others get cells no wider than they need.
        ("| Ab | B |\n|----|---|\n| a | b‸ |", "⇥", "| Ab | B |\n|----|---|\n| a | b |\n| ‸ |  |"),
        ("| Ab | B |\n|----|---|\n| a  | b‸ |", "⇥", "| Ab | B |\n|----|---|\n| a  | b |\n| ‸   |   |"),
        ("> | A | B |\n> |---|---|\n> | a | b‸ |", "⇥c", "> | A | B |\n> |---|---|\n> | a | b |\n> | c‸  |   |"),
        ("| A‸ | B |\n|---|---|\n| a | b |\n\nNext", "↩", "| A | B |\n|---|---|\n| a‸ | b |\n\nNext"),
        ("| A | B |\n|---|---|\n| a‸ | b |\n\nNext", "↩", "| A | B |\n|---|---|\n| a | b |\n\n‸Next"),
        ("| A | B |\n|---|---|\n| a‸ | b |", "↩", "| A | B |\n|---|---|\n| a | b |\n\n‸")
    ], ["\n", "\r\n"])
func keysInACell(row: (before: String, keys: String, after: String), lineBreak: String) {
    #expect(typed(row.keys, in: row.before, lineBreak) == row.after)
}

@Test("What's pasted in a cell stays in it") func aPasteStaysInItsCell() {
    var page = Open("| A | B |\n|---|---|\n| a‸ | b |")
    page.make(page.writer.paste(" one\n  two | three\n", at: page.selection.location))
    #expect(page.marked == "| A | B |\n|---|---|\n| a one two \\| three‸ | b |")
}

@Test("Words copied from a cell have no backslash before a bar") func aCopyIsAsShown() {
    let page = Open("| A | B |\n|---|---|\n| ‸a \\| b‸ | b |")
    #expect(page.writer.markdown(page.selection) == "a | b")
}

@Test(
    "Rows and columns",
    arguments: [
        (PageTable.Change.addRow, "| A | B |\n|---|---|\n| a | b |\n| c | d |\n| ‸  |   |"),
        (.addColumn, "| A | B | ‸  |\n|---|---|---|\n| a | b |   |\n| c | d |   |"),
        (.deleteRow(.init(row: 1, column: 0)), "| A | B |\n|---|---|\n| c‸ | d |"),
        (.deleteRow(.init(row: 0, column: 0)), nil),
        (.deleteColumn(.init(row: 1, column: 0)), "| B |\n|---|\n| b‸ |\n| d |"),
        (.moveRow(.init(row: 1, column: 1), down: true), "| A | B |\n|---|---|\n| c | d |\n| a | b‸ |"),
        (.moveRow(.init(row: 1, column: 1), down: false), nil),
        (.moveRow(.init(row: 2, column: 1), down: true), nil),
        (.moveColumn(.init(row: 2, column: 0), right: true), "| B | A |\n|---|---|\n| b | a |\n| d | c‸ |"),
        (.moveColumn(.init(row: 2, column: 0), right: false), nil)
    ] as [(PageTable.Change, String?)], ["\n", "\r\n"])
func rowsAndColumnsChange(row: (change: PageTable.Change, after: String?), lineBreak: String) {
    var page = Open("| A‸ | B |\n|---|---|\n| a | b |\n| c | d |", lineBreak)
    let edit = page.writer.change(table: row.change)
    page.make(edit)
    #expect((edit == nil ? nil : page.marked) == row.after)
}

@Test("A column keeps its side, and lines without outer bars get them") func columnsKeepTheirSide() {
    var page = Open("Part | Who‸\n:--- | ---:\nCopy | Anna\nLast")
    page.make(page.writer.change(table: .moveColumn(.init(row: 0, column: 1), right: false)))
    #expect(page.text == "| Who|Part |\n| ---:|:--- |\n| Anna|Copy |\n|  |Last|")
    #expect(page.map.table?.sides == [.right, .left])
}

@Test(
    "The caret goes from cell to cell",
    arguments: [
        // Out of the last word of one cell to the next, and back; past marks in one step.
        ("Up\n\n| A‸ | B |\n|---|---|\n| **a** | b |", 1, "Up\n\n| A | ‸B |\n|---|---|\n| **a** | b |"),
        ("Up\n\n| A | B‸ |\n|---|---|\n| **a** | b |", 1, "Up\n\n| A | B |\n|---|---|\n| ‸**a** | b |"),
        ("Up\n\n| A | B |\n|---|---|\n| **a‸** | b |", 1, "Up\n\n| A | B |\n|---|---|\n| **a** | ‸b |"),
        ("Up\n\n| A | B |\n|---|---|\n| **a** | ‸b |", -1, "Up\n\n| A | B |\n|---|---|\n| **a‸** | b |"),
        ("Up\n\n| ‸A | B |\n|---|---|\n| **a** | b |", -1, "Up‸\n\n| A | B |\n|---|---|\n| **a** | b |"),
        ("| A | B |\n|---|---|\n| a | b‸ |\n\nDown", 1, "| A | B |\n|---|---|\n| a | b |\n\n‸Down"),
        ("| A | B |\n|---|---|\n| a | b‸ |", 1, "| A | B |\n|---|---|\n| a | b‸ |")
    ])
func theCaretCrossesCells(before: String, by step: Int, after: String) {
    var page = Open(before)
    let from = page.selection.location
    page.selection.location = page.writer.settled(from + step, from: from)
    #expect(page.marked == after)
}

@Test("A click among the marks lands in the cell it's nearest to") func aClickLandsInACell() {
    let text = "| A |   | **c** |\n|---|---|---|", page = Open("‸" + text)
    let places = (0...17).map { page.writer.settled($0) }
    #expect(places == [2, 2, 2, 3, 3, 6, 6, 6, 6, 10, 10, 10, 10, 13, 13, 13, 13, 13])
}

@Test(
    "A table with what only the reading page draws isn't typed in",
    arguments: [("a", true), ("**a**", true), ("![](a.png)", false), ("<br>", false), ("$x$", false)])
func drawnCellsAreTold(cell: String, isWhole: Bool) throws {
    let text = "| A | B |\n|---|---|\n| \(cell) | b |", map = PageMap(text)
    #expect(try #require(map.opening(map.rows[0], in: text)).isWhole == isWhole)
}

@Test("A table's rows are cells, as the reading page's are") func cellsAreTheReadingPages() throws {
    let marks = ["|", " ", "\\", "a", "*", "`", "-", "\\|"]
    var seed: UInt64 = 7
    func next(_ below: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(seed >> 33) % below
    }
    var read = 0
    for _ in 0..<400 {
        let line = "| x" + (0..<next(9)).map { _ in marks[next(marks.count)] }.joined() + "| z |"
        let text =
            "| A | B | C | D | E | F | G | H | I | J | K |\n|" + String(repeating: "---|", count: 11) + "\n" + line
        let map = PageMap(text)
        guard map.rows.count == 1, let open = map.opening(map.rows[0], in: text)?.map else { continue }
        let html = MarkdownHTML.render(text), cells = html.components(separatedBy: "<td").dropFirst()
        let filled = cells.lastIndex { $0.contains("z<") }.map { $0 - cells.startIndex + 1 }
        #expect(open.table?.rows[1].count == filled, "\(line)")
        read += 1
    }
    #expect(read > 300)
}
