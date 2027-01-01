import AppKit
import Foundation
import Markdown
import TestSupport
import Testing

@testable import AppTestKit
@testable import DesignKit
@testable import EditorKit

/// A table typed in on a page: real keys and clicks in its cells.
extension PageEditingTests {
    private static let table = "Up\n\n| Part | Who |\n|---|---|\n| Copy | Anna |\n| Demo | Tom |\n\nDown"

    /// A page whose tables are drawn, so they open in their cells. With the caret in one, it's open.
    private func tablePage(_ marked: String, width: CGFloat = 900) -> CodeEditor {
        let editor = page(marked, width: width), at = editor.selectedRange.location
        editor.drawObjects = { _ in [:] }
        guard marked.contains("‸"), editor.textView.page.map.rows.contains(where: { $0.kind == .object(.table) }) else {
            return editor
        }
        editor.textView.openAtCaret()
        editor.textView.setSelectedRange(NSRange(location: at, length: 0))
        return editor
    }

    private func table(_ replaced: String, _ new: String) -> String {
        Self.table.replacingOccurrences(of: replaced, with: new)
    }

    /// Every key does in a cell what it does in words, and stays in the table's Markdown.
    @Test func keysWorkInCells() {
        let rows: [(start: String, keys: String, end: String)] = [
            (table("Anna", "Anna‸"), " B", table("Anna", "Anna B‸")),
            (table("Anna", "Anna‸"), " |b", table("Anna", "Anna \\|b‸")),
            (table("Anna", "Anna‸"), "⌫⌫⌫⌫⌫x", table("Anna", "x‸")),
            (table("Anna", "‸Anna"), "⌦⌦⌦⌦⌦x", table("Anna", "x‸")),
            (table("Anna", "One two‸"), "⌥", table("Anna", "One ‸")),
            // ⌥⌫ and ⌘⌫ at a cell's start leave the cell before it
            (table("Anna", "‸Anna"), "⌥⌫⌘", table("Anna", "‸Anna")),
            (table("Anna", "One two‸"), "⌘x", table("Anna", "x‸")),
            (table("Anna", "One‸ two"), "⌥x", table("Anna", "x‸ two")),
            // from cell to cell
            (table("Copy", "Copy‸"), "\tx", table("Anna", "Annax‸")),
            (table("Copy", "Copy‸"), "→x", table("Anna", "x‸Anna")),
            (table("Anna", "‸Anna"), "←x", table("Copy", "Copyx‸")),
            (table("Tom", "Tom‸"), "→x", table("Down", "x‸Down")),
            (table("Tom", "Tom‸"), "\tx", table("| Tom |", "| Tom |\n| x‸ |  |")),
            (table("Copy", "Copy‸"), "\nx", table("Demo", "Demox‸")),
            (table("Copy", "Copy‸"), "»x", table("Anna", "Annax‸")),
            // lines
            (table("Anna", "‸Anna"), "↓x", table("Tom", "x‸Tom")),
            (table("Anna", "‸Anna"), "↓↓x", table("Down", "Downx‸")),
            (table("Copy", "‸Copy"), "↑↑x", table("Up", "Ux‸p")),
            (table("Up", "‸Up"), "↓x", table("Part", "x‸Part")),
            (
                table("Up", "Up and a few more words‸"), "↓x",
                table("Who", "Whox‸").replacing("Up", with: "Up and a few more words")
            ),
            (
                table("Down", "Down and a few more words‸"), "↑x",
                table("Tom", "Tomx‸").replacing("Down", with: "Down and a few more words")
            ),
            (table("Down", "‸Down"), "↑x", table("Demo", "x‸Demo")),
            (table("Up", "Up‸"), "→x", table("Part", "x‸Part")),
            (table("Down", "‸Down"), "←x", table("Tom", "Tomx‸")),
            (table("Anna", "An‸na"), "↦x", table("Anna", "Annax‸")),
            (table("Anna", "An‸na"), "↤x", table("Anna", "x‸Anna"))
        ]
        for row in rows {
            let editor = tablePage(row.start)
            press(row.keys, in: editor)
            #expect(marked(editor) == row.end, "\(row.start) + \(row.keys)")
        }
    }

    /// A click puts the caret in the cell under it, in the empty part of one too, in every row and column; the first
    /// one opens the table.
    @Test(arguments: [("Part", "Copy", ""), ("**Part**", "**Copy**", "`x`")])   // marks a cell starts with are hidden
    func aClickGoesToItsCell(head: String, first: String, last: String) throws {
        let long =
            "words that go on until the line is full and wraps to the next one, and then a few more, as far as it is"
        let text =
            "Up\n\n| \(head) | Who | State |\n|---|:-:|--:|\n| \(first) | \(long) | Done |\n| \(last) | Tom |  |\n\nDown"
        let editor = tablePage(text), tv = editor.textView
        #expect(tv.page.map.table == nil)
        tv.page.settles = true   // as a key that moves the caret there
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.page.settles = false
        let table = try #require(tv.page.map.table)
        for place in table.places {
            let frame = try #require(tv.cellFrame(place)), cell = try #require(table[place])
            for (x, y) in [(0.02, 0.1), (0.5, 0.5), (0.98, 0.9)] {
                let point = NSPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y)
                #expect(tv.cell(at: point) == place)
                let at = tv.writer.settled(tv.characterIndexForInsertion(at: point))
                #expect(cell.words.location <= at && at <= NSMaxRange(cell.words), "\(place) \(x) \(y): \(at)")
            }
            // At its ends the caret is in its own cell, on its first and its last line.
            let first = tv.lineRect(at: cell.words.location), last = tv.lineRect(at: NSMaxRange(cell.words))
            #expect(frame.contains(first.origin) && frame.contains(last.origin), "\(place)")
            #expect((last.minY > first.minY) == (cell.words.length > 100))
        }
        // The rows are one under another, and the page goes on under the last one.
        let down = tv.lineRect(at: (text as NSString).range(of: "Down").location), grid = try #require(tv.gridFrame)
        #expect(grid.maxY + PageStrip.room <= down.minY)
    }

    /// A table wider than the page's column goes on to the right of it, drawn whole and open: nothing cuts it off there.
    @Test func aWideTableIsNotCutOff() async throws {
        let line = "|" + String(repeating: " A few words |", count: 9) + "\n"
        let text =
            "Up\n\n" + line + "|" + String(repeating: "---|", count: 9) + "\n" + line
            + "\nDown"
        let editor = page(text, width: 1500), tv = editor.textView
        tv.window?.orderFront(nil)
        let size = NSSize(width: 1000, height: 90)
        editor.drawObjects = { objects in
            objects.reduce(into: [:]) {
                let red = NSImage(size: size, flipped: false) { rect in
                    NSColor.red.setFill()
                    rect.fill()
                    return true
                }
                $0[$1] = PagePicture(image: red, size: size)
            }
        }
        #expect(try await waitFor(3) { editor.object(at: tv.lineRect(at: 4).origin)?.picture?.size == size })
        let frame = try #require(editor.object(at: tv.lineRect(at: 4).origin)?.frame)
        #expect(frame.width == size.width && frame.width > tv.page.column + 100)
        let shot = try #require(tv.bitmapImageRepForCachingDisplay(in: tv.visibleRect))
        tv.cacheDisplay(in: tv.visibleRect, to: shot)
        let scale = CGFloat(shot.pixelsWide) / tv.visibleRect.width
        let right = shot.colorAt(
            x: Int((frame.maxX - 20) * scale), y: Int((frame.midY - tv.visibleRect.minY) * scale))
        #expect((right?.redComponent ?? 0) > 0.8 && (right?.greenComponent ?? 1) < 0.4)

        #expect(try click(editor, at: NSPoint(x: frame.minX + 20, y: frame.midY)))
        let container = try #require(tv.textContainer), grid = try #require(tv.page.grid)
        #expect(grid.edges[9] > tv.page.column)
        // As the page's height changes, the text view makes the container as wide as the column if it's let.
        tv.setFrameSize(NSSize(width: tv.frame.width, height: tv.frame.height + 100))
        #expect(container.size.width > grid.edges[9])
        for width in [1400, 1500] {
            tv.window?.setContentSize(NSSize(width: width, height: 600))
            editor.view.layoutSubtreeIfNeeded()
            #expect(container.size.width > (tv.page.grid?.edges[9] ?? .infinity))
        }
    }

    /// The first click on a drawn table opens it with the caret in the cell clicked, and a click elsewhere closes it.
    @Test func aDrawnTableOpensInTheCellClicked() async throws {
        let size = NSSize(width: 200, height: 141), text = Self.table, editor = page(text), tv = editor.textView
        editor.drawObjects = { objects in
            Dictionary(uniqueKeysWithValues: objects.map { ($0, PagePicture(image: NSImage(size: size), size: size)) })
        }
        #expect(try await waitFor(3) { editor.object(at: tv.lineRect(at: 4).origin)?.picture?.size == size })
        let frame = try #require(editor.object(at: tv.lineRect(at: 4).origin)?.frame)
        #expect(try click(editor, at: NSPoint(x: frame.maxX - 60, y: frame.minY + 60)))
        press("x", in: editor)
        #expect(editor.text.replacingOccurrences(of: "x", with: "") == text && !editor.text.contains("| Anna |"))
        let row = tv.page.map.rows[1]
        #expect(tv.page.hasCells(row) && !tv.page.isOpen(row) && !tv.page.isDrawn(row))
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(tv.page.isDrawn(tv.page.map.rows[1]) && tv.page.map.table == nil && tv.page.grid == nil)
    }

    /// A table from the "/" list is typed in at once, from its first cell on.
    @Test func aTableFromTheListOpensInItsFirstCell() {
        let editor = page("One\n\n‸")
        editor.drawObjects = { _ in [:] }
        press("/tab\nPart\tWho\tState\tCopy", in: editor)
        #expect(editor.textView.page.map.table?.rows.count == 3)
        #expect(marked(editor).hasPrefix("One\n\n| Part    | Who    | State    |\n| --- | --- | --- |\n| Copy‸    |"))
    }

    /// A cell with a picture, HTML or a formula: only the reading page draws those, so the table opens as Markdown.
    @Test(arguments: ["![](a.png)", "a<br>b", "$x$"])
    func aTableWithMoreThanWordsOpensAsMarkdown(cell: String) {
        let editor = tablePage(table("Anna", "‸\(cell)")), page = editor.textView.page
        #expect(page.map.table == nil && page.isOpen(page.map.rows[1]))
    }

    /// Typing HTML in a cell doesn't turn the table to Markdown under the caret.
    @Test func aCellStaysOpenWhateverIsTyped() {
        let editor = tablePage(table("Anna", "Anna‸"))
        press("<br>x", in: editor)
        #expect(marked(editor) == table("Anna", "Anna<br>x‸") && editor.textView.page.map.table != nil)
    }

    /// The strips show under the pointer, on the open table only, and add a row or a column; the menu of a cell does
    /// the rest.
    @Test func stripsAndTheMenuChangeTheTable() throws {
        let editor = tablePage(table("Anna", "Anna‸")), tv = editor.textView
        let frame = try #require(tv.gridFrame)
        tv.pointStrips(at: NSPoint(x: frame.midX, y: frame.maxY + 60))
        #expect(tv.strips.allSatisfy { $0.isHidden })
        tv.pointStrips(at: NSPoint(x: frame.midX, y: frame.midY))
        #expect(tv.strips.count == 2 && !tv.strips.contains(where: \.isHidden))
        tv.strips.forEach { $0.layer?.removeAllAnimations() }   // the pointer came long ago
        tv.strips[0].clicked()
        #expect(tv.strips.allSatisfy { !$0.isHidden && $0.layer?.animation(forKey: "opacity") == nil })
        press("New", in: editor)
        #expect(editor.text.contains("| Part | Who | New  |\n|---|---|---|\n| Copy | Anna |   |"))
        #expect(tv.strips.allSatisfy { $0.isHidden })   // never while typing
        tv.strips[1].clicked()
        press("Last", in: editor)
        #expect(editor.text.contains("| Demo | Tom |   |\n| Last |  |  |\n\nDown"))

        let menu = NSMenu(), grid = try #require(tv.gridFrame)
        tv.addBlockItems(to: menu, at: NSPoint(x: grid.minX + 20, y: grid.minY + 47 + 20))
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(
            titles == [
                "Move Row Up", "Move Row Down", "Move Column Left", "Move Column Right", "Delete Row", "Delete Column",
                "Duplicate", "Copy as Markdown", "Delete Table"
            ])
        #expect(
            menu.items.filter { $0.action == nil && !$0.isSeparatorItem }.map(\.title) == [
                "Move Row Up", "Move Column Left"
            ])
        let item = try #require(menu.items.first { $0.title == "Move Row Down" })
        (item.target as? ClosureTarget)?.fire()
        #expect(editor.text.contains("| Demo | Tom |   |\n| Copy | Anna |   |\n| Last |"))
    }

    /// Undo takes back typing in a cell and a row added, and the table stays open.
    @Test func undoWorksInCells() {
        let editor = tablePage(table("Tom", "Tom‸")), tv = editor.textView, before = editor.text
        tv.breakUndoCoalescing()
        press("x\ty", in: editor)
        #expect(editor.text.contains("| Demo | Tomx |\n| y |  |"))
        tv.undoManager?.undo()
        #expect(editor.text == before && tv.page.map.table?.rows.count == 3)
    }

    /// Columns are as wide as their words; when that's more than there's room for, long ones wrap, and only with no
    /// other way words are broken.
    @Test func columnsFitTheRoom() {
        let rows: [(steps: [[CGFloat]], room: CGFloat, widths: [CGFloat])] = [
            ([[100, 50, 80], [100, 50, 80], [60, 50, 80]], 300, [100, 50, 80]),
            ([[100, 500, 80], [100, 60, 80], [40, 60, 80]], 300, [100, 120, 80]),
            ([[400, 600], [50, 50], [50, 50]], 550, [225, 325]),
            ([[200, 300], [200, 100], [80, 100]], 240, [140, 100]),
            ([[400, 500, 80], [400, 500, 80], [400, 500, 80]], 300, [110, 110, 80])
        ]
        for row in rows { #expect(PageGrid.widths(row.steps, room: row.room) == row.widths) }
    }

    /// A selection that goes past a cell's words fills the cell, one inside them only the words, and nothing outside of
    /// the cells it touches.
    @Test func aSelectionIsFilledCellByCell() throws {
        let editor = tablePage(table("Anna", "Anna‸")), tv = editor.textView, text = editor.text as NSString
        let lm = try #require(tv.layoutManager as? EditorLayoutManager), origin = tv.textContainerOrigin
        func grounds(_ from: String, _ to: String) -> [NSRect] {
            let start = text.range(of: from).location
            let range = NSRange(location: start, length: NSMaxRange(text.range(of: to)) - start)
            return lm.cellGrounds(range).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
        }
        func cell(_ row: Int, _ column: Int) throws -> NSRect {
            try #require(tv.cellFrame(.init(row: row, column: column)))
        }
        let words = grounds("nn", "nn"), anna = try cell(1, 1)
        #expect(words.count == 1 && anna.contains(words[0]) && words[0].width < anna.width / 2)
        let across = grounds("opy", "De")
        #expect(across.count == 3)
        #expect(try cell(1, 0).contains(across[0]) && cell(2, 0).contains(across[2]))
        #expect(anna.contains(across[1]) && across[1].width == anna.width - 1)

        // The text's own ground for it, from over the table to under it, is left only where the selection goes there.
        let frame = try #require(tv.gridFrame), whole = frame.insetBy(dx: 0, dy: -60), all = editor.text as NSString
        for (from, to, isOver, isUnder) in [
            ("Copy", "Tom", false, false), ("Up", "Tom", true, false), ("Copy", "Down", false, true),
            ("Up", "Down", true, true)
        ] {
            let start = all.range(of: from).location, end = NSMaxRange(all.range(of: to))
            let grounds = lm.grounds([whole], of: NSRange(location: start, length: end - start))
            #expect(grounds.contains { $0.minY < frame.minY } == isOver, "\(from)…\(to)")
            #expect(grounds.contains { $0.maxY > frame.maxY } == isUnder, "\(from)…\(to)")
        }
    }

    /// Whatever is typed in the cells, the file keeps a table of the same columns, the caret stays in a cell's words,
    /// and the page looks as one opened with that text.
    @Test func anyKeysKeepTheTable() {
        var random = Seeded(state: 24)
        let keys = Array("ab |*`_\\<[]()⌫⌦⌥←→↑↓«»↤↦\t⇤\n⇢⇠")
        for _ in 0..<60 {
            let editor = tablePage(table("Anna", "Anna‸")), tv = editor.textView
            var typed = ""
            for _ in 0..<30 {
                typed.append(keys.randomElement(using: &random) ?? "a")
                press(String(typed.suffix(1)), in: editor)
                guard let table = tv.page.map.table else { break }   // ↑ ↓ ← → went out of it
                let at = tv.selectedRange()
                #expect(table.columns == 2 && table.rows.allSatisfy { $0.count == 2 }, "\(typed.debugDescription)")
                #expect(at.length > 0 || table.cell(at: at.location) != nil, "\(typed.debugDescription)")
            }
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            let fresh = page(editor.text)
            fresh.drawObjects = { _ in [:] }
            #expect(tv.page.map == fresh.textView.page.map, "\(typed.debugDescription)")
            #expect(tv.textStorage?.isEqual(to: fresh.textView.textStorage ?? NSTextStorage()) == true)
            #expect(tv.frame.height == fresh.textView.frame.height, "\(typed.debugDescription)")
        }
    }

    /// Letters an input method is still putting together stand in their cell, and the cells after them go on.
    @Test func anInputMethodWritesInACell() throws {
        let editor = tablePage(table("Copy", "Copy‸")), tv = editor.textView
        tv.setMarkedText("にほんご", selectedRange: NSRange(location: 4, length: 0), replacementRange: tv.selectedRange())
        #expect(tv.hasMarkedText() && tv.page.grid?.table == tv.page.map.table)
        let text = editor.text as NSString
        for (words, column) in [("Copyにほんご", 0), ("Anna", 1)] {
            let cell = try #require(tv.cellFrame(.init(row: 1, column: column)))
            #expect(cell.contains(tv.lineRect(at: text.range(of: words).location).origin), "\(words)")
        }
        tv.insertText("日本語", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(marked(editor) == table("Copy", "Copy日本語‸"))
    }

    /// The find bar selects a word in a drawn table: it opens with the word selected.
    @Test func aFoundWordOpensItsTable() {
        let editor = tablePage(Self.table), tv = editor.textView, word = (editor.text as NSString).range(of: "Tom")
        #expect(tv.page.map.table == nil)
        tv.setSelectedRange(word)
        #expect(tv.page.map.table != nil && tv.selectedRange() == word)
    }

    /// An agent changes the file while a table is typed in: the caret stays in its cell, and when the table goes the
    /// page shows what's there now.
    @Test func aChangeFromOutsideShowsInAnOpenTable() {
        let editor = tablePage(table("Tom", "Tom‸")), page = editor.textView.page
        editor.setText(editor.text.replacingOccurrences(of: "| Copy |", with: "| Words | Olga |\n| Copy |"))
        press("x", in: editor)
        #expect(marked(editor).contains("| Words | Olga |\n| Copy | Anna |\n| Demo | Tomx‸ |"))
        #expect(page.map.table?.rows.count == 4 && page.grid?.heights.count == 4)
        editor.setText("Up\n\nNo table\n\nDown")
        #expect(page.map == PageMap(editor.text) && page.grid == nil)
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
