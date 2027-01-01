import AppKit
import Foundation
import Markdown
import TestSupport
import Testing

@testable import AppTestKit
@testable import DesignKit
@testable import EditorKit

/// What goes on a page by "/", by the handle and its menu, and pictures.
extension PageEditingTests {
    private static let esc = #selector(NSResponder.cancelOperation(_:))

    /// "/" on an empty line opens the list: letters narrow it, Return puts in what's chosen, and anywhere else it's a
    /// slash.
    @Test func aSlashAddsABlock() {
        let empty = "\n|     |     |     |"
        let rows: [(start: String, keys: String, end: String)] = [
            ("‸", "/\nWords", "Words‸"), ("‸", "/↓\nPlan", "# Plan‸"), ("‸", "/head\nPlan", "# Plan‸"),
            ("‸", "/bul\none\ntwo", "- one\n- two‸"), ("‸", "/num\none", "1. one‸"), ("‸", "/to-\nBuy", "- [ ] Buy‸"),
            ("One\n\n‸", "/quo\nSaid", "One\n\n> Said‸"), ("‸", "/code\nlet a", "```\nlet a‸\n```"),
            ("‸", "/div\nWords", "---\n\nWords‸"), ("‸", "/div\tWords", "---\n\nWords‸"),
            ("‸", "/tab\nPart", "| Part‸" + "    |     |     |\n| --- | --- | --- |" + empty + empty + "\n\n"),
            ("- one\n- ‸", "/head\nPlan", "- one\n\n# Plan‸"),
            // letters that find nothing close it, and it's back when they're gone
            ("‸", "/usr/bin\nx", "/usr/bin\n\nx‸"), ("‸", "/quoz⌫\nSaid", "> Said‸"), ("‸", "/ x\ny", "/ x\n\ny‸"),
            ("a ‸", "/\nx", "a /\n\nx‸"), ("‸b", "/\nx", "/\n\nx‸b")
        ]
        for row in rows {
            let editor = page(row.start)
            press(row.keys, in: editor)
            #expect(marked(editor) == row.end, "\(row.start) + \(row.keys)")
            #expect(!editor.textView.slash.isOpen, "\(row.keys)")
        }
    }

    @Test func theSlashListClosesByItself() {
        let editor = page("One\n\n‸"), tv = editor.textView
        press("/", in: editor)
        #expect(tv.slash.isOpen)
        #expect(!tv.slash.items.contains { $0.kind == "photo" })   // nobody saves pictures here
        tv.doCommand(by: Self.esc)
        #expect(!tv.slash.isOpen && editor.text == "One\n\n/")
        press("h", in: editor)
        #expect(!tv.slash.isOpen)
        press("⌫⌫/", in: editor)
        #expect(tv.slash.isOpen)
        press("↑", in: editor)   // the list's key while it's open
        #expect(tv.selectedRange().location == 6)
        tv.setSelectedRange(NSRange(location: 1, length: 0))
        #expect(!tv.slash.isOpen)
    }

    // MARK: The handle

    private func middle(_ words: String, in editor: CodeEditor) -> NSPoint {
        let tv = editor.textView, line = tv.lineRect(at: (editor.text as NSString).range(of: words).location)
        return NSPoint(x: line.minX + 5, y: line.midY)
    }

    /// The handle stands in the margin beside the block under the pointer, and goes with the first key.
    @Test func theHandleFollowsThePointer() throws {
        let editor = page("# Plan\n\n- one\n- two\n\n> said\n> more‸"), tv = editor.textView
        let handle = PageHandle(tv)
        tv.handle = handle
        for (words, row) in [("Plan", 0), ("two", 2), ("said", 3)] {
            handle.point(at: middle(words, in: editor))
            #expect(handle.row == row && !handle.isHidden, "\(words)")
            #expect(handle.frame.maxX == tv.textContainerOrigin.x - 8)
            #expect(abs(handle.frame.midY - middle(words, in: editor).y) <= 1, "\(words)")
        }
        press("x", in: editor)
        #expect(handle.isHidden && handle.row == nil)
        handle.point(at: NSPoint(x: 100, y: tv.bounds.maxY - 1))   // under the last block
        #expect(handle.isHidden)
        let narrow = page("Words", width: 400)
        let small = PageHandle(narrow.textView)
        small.point(at: middle("Words", in: narrow))
        #expect(small.frame.minX >= 0 && small.frame.maxX <= narrow.textView.textContainerOrigin.x)
    }

    /// Dragged by the handle, a block lands at the line nearest to the pointer; sideways, an item goes into a list.
    @Test func aBlockIsDragged() {
        let rows: [(text: String, drag: String, over: String, dx: CGFloat, end: String)] = [
            ("- one\n- two\n- three", "three", "one", 0, "- three\n- one\n- two"),
            ("One\n\nTwo\n\nThree", "One", "Three", 0, "Two\n\nThree\n\nOne"),
            ("# A\n\na\n\n# B\n\nb", "B", "A", 0, "# B\n\nb\n\n# A\n\na"),
            ("- one\n- two\n- three", "two", "two", 34, "- one\n- two\n- three"),   // only Tab starts a new list
            ("- one\n  - in\n- two\n- three", "two", "two", 34, "- one\n  - in\n  - two\n- three")
        ]
        for row in rows {
            let editor = page(row.text), tv = editor.textView, from = middle(row.drag, in: editor)
            let at = tv.page.map.row(at: (row.text as NSString).range(of: row.drag).location)
            let over = middle(row.over, in: editor)
            let y = over.y == from.y ? over.y - 13 : over.y + (over.y < from.y ? -14 : 14)
            let drag = PageDrag(tv, block: tv.writer.block(at, moves: true), from: from)
            #expect(tv.subviews.contains { $0 is FloatingCard })
            drag.move(to: NSPoint(x: from.x + row.dx, y: y))
            #expect(tv.landing?.place != nil && tv.landing?.dimmed != nil)
            drag.drop()
            #expect(editor.text == row.end, "\(row.text)")
            #expect(tv.landing == nil && !tv.subviews.contains { $0 is FloatingCard })
            if row.end != row.text { tv.undoManager?.undo() }
            #expect(editor.text == row.text)
        }
    }

    /// The same from the handle's press: a hand that barely moves is a click, and Esc leaves everything as it was.
    /// (`nextEvent` in a test ends the process, so the events go in by hand.)
    @Test func theHandleTakesTheMouse() throws {
        for isDropped in [true, false] {
            let editor = page("One\n\nTwo\n\nThree"), tv = editor.textView, window = try #require(tv.window)
            let handle = PageHandle(tv)
            handle.point(at: middle("Three", in: editor))
            let start = tv.convert(NSPoint(x: handle.frame.midX, y: handle.frame.midY), to: nil)
            func mouse(_ type: NSEvent.EventType, _ up: CGFloat) throws -> NSEvent {
                try #require(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: start.x, y: start.y + up), modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            let esc = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
            #expect(!handle.take(try mouse(.leftMouseDragged, 2), from: start))
            #expect(tv.landing == nil && !handle.isHidden)
            #expect(!handle.take(try mouse(.leftMouseDragged, 200), from: start))
            #expect(tv.landing?.place?.row == 0 && handle.isHidden)
            #expect(handle.take(isDropped ? try mouse(.leftMouseUp, 200) : esc, from: start))
            #expect(editor.text == (isDropped ? "Three\n\nOne\n\nTwo" : "One\n\nTwo\n\nThree"))
            #expect(tv.landing == nil)
        }
    }

    /// ⌥↑ and ⌥↓ move the block the caret is in, and the caret with it.
    @Test func theKeysMoveABlock() {
        for (start, down, end) in [
            ("One\n\nTw‸o", false, "Tw‸o\n\nOne"), ("- o‸ne\n- two", true, "- two\n- o‸ne"), ("O‸ne", true, "O‸ne")
        ] {
            let editor = page(start)
            editor.moveLines(down: down)
            #expect(marked(editor) == end, "\(start)")
        }
    }

    // MARK: The block's menu

    private func pick(_ path: [String], in menu: NSMenu) throws {
        let item = try #require(menu.items.first { $0.title == path[0] })
        if path.count > 1 { return try pick(Array(path.dropFirst()), in: #require(item.submenu)) }
        (item.target as? ClosureTarget)?.fire()
    }

    /// The menu of a block: its kind is checked under Turn Into, and each item does what it says.
    @Test func aBlockHasItsMenu() throws {
        let rows: [(text: String, words: String, pick: [String], end: String)] = [
            ("One\n\nTwo", "One", ["Turn Into", "Heading 2"], "## One‸\n\nTwo"),
            ("- one\n  - in\n- two", "one", ["Turn Into", "To-do"], "- [ ] one‸\n  - in\n- two"),
            ("> a\n>\n> b", "a", ["Turn Into", "Text"], "a\n\nb‸"),
            ("One\n\nTwo", "One", ["Duplicate"], "One\n\n‸One\n\nTwo"), ("One\n\nTwo", "One", ["Delete"], "‸Two")
        ]
        for row in rows {
            let editor = page(row.text), menu = NSMenu(), tv = editor.textView
            tv.pasteboard = board("")
            tv.addBlockItems(to: menu, at: middle(row.words, in: editor))
            let kinds = menu.items.first { $0.submenu != nil }?.submenu?.items ?? []
            #expect(kinds.filter { $0.state == .on }.count == 1)
            try pick(["Copy as Markdown"], in: menu)
            #expect(row.text.hasPrefix(try #require(tv.pasteboard.string(forType: .string))))
            try pick(row.pick, in: menu)
            #expect(marked(editor) == row.end, "\(row.text) \(row.pick)")
        }
    }

    /// A right-click in a selection is for all it touches, and one on a table has nothing to turn it into.
    @Test func aRightClickInASelectionIsForAllOfIt() throws {
        let editor = page("One\n\nTwo\n\nThree"), menu = NSMenu()
        editor.textView.setSelectedRange(NSRange(location: 1, length: 6))
        editor.textView.addBlockItems(to: menu, at: middle("Two", in: editor))
        try pick(["Turn Into", "Bulleted List"], in: menu)
        #expect(editor.text == "- One\n- Two\n\nThree")
        let table = page("| A |\n|---|\n| 1 |"), other = NSMenu()
        table.textView.addBlockItems(to: other, at: middle("| A", in: table))
        #expect(other.items.map(\.title) == ["", "Duplicate", "Copy as Markdown", "", "Delete Table"])
    }

    /// An agent changed the file while a block was dragged, or its menu was open: the rows are others now, so nothing
    /// moves and nothing goes.
    @Test func aChangedTextIsLeftAlone() throws {
        let editor = page("One\n\nTwo\n\nThree"), tv = editor.textView, menu = NSMenu(),
            from = middle("Three", in: editor)
        tv.addBlockItems(to: menu, at: from)
        let drag = PageDrag(tv, block: tv.writer.block(2, moves: true), from: from)
        drag.move(to: middle("One", in: editor))
        editor.setText("New")
        drag.drop()
        #expect(editor.text == "New" && tv.landing == nil)
        for item in [["Delete"], ["Duplicate"], ["Turn Into", "Quote"]] {
            try pick(item, in: menu)
            #expect(editor.text == "New")
        }
    }

    // MARK: Pictures

    /// A picture that's pasted, dropped or chosen is given to the app to save, and stands in a paragraph of its own.
    @Test func aPictureIsSavedAndShown() async throws {
        let rows: [(start: String, before: Int?, end: String)] = [
            ("One‸\n\nTwo", nil, "One\n\n![shot](shot.png)\n\n‸Two"), ("‸", nil, "![shot](shot.png)\n\n‸"),
            ("One\n\nTwo‸", 1, "One\n\n![shot](shot.png)\n\n‸Two"), ("One‸", 0, "![shot](shot.png)\n\n‸One")
        ]
        for row in rows {
            let editor = page(row.start)
            editor.savePicture = { _ in ("shot.png", "shot") }
            editor.textView.addPictures([.data(Data())], before: row.before)
            #expect(try await waitFor(3) { editor.text.contains("shot") })
            #expect(marked(editor) == row.end, "\(row.start)")
        }
    }

    /// Dropped from Finder, a picture lands at the line shown under the pointer.
    @Test func aPictureIsDropped() async throws {
        let editor = page("One\n\nTwo"), tv = editor.textView
        editor.savePicture = { image in
            guard case .file(let file) = image else { return nil }
            return (file.lastPathComponent, "shot")
        }
        let one = middle("One", in: editor), drag = FileDrag(at: tv.convert(NSPoint(x: one.x, y: one.y + 12), to: nil))
        #expect(tv.draggingEntered(drag) == .copy)
        #expect(tv.landing?.place?.row == 1 && tv.landing?.dimmed == nil)
        #expect(tv.prepareForDragOperation(drag) && tv.performDragOperation(drag))
        #expect(tv.landing == nil)
        #expect(try await waitFor(3) { editor.text == "One\n\n![shot](kelp-shot.png)\n\nTwo" })
    }

    @Test func aSlashChoosesAPicture() async throws {
        let editor = page("‸")
        var asked: [PageImage] = []
        editor.savePicture = {
            asked.append($0)
            return ("a%20b.png", "a b")
        }
        press("/pic\n", in: editor)
        #expect(try await waitFor(3) { editor.text.hasPrefix("![a b](a%20b.png)") })
        #expect(asked == [.choose])
    }

    /// A picture copied from a page comes with its address, which isn't pasted as words; words with a picture of them
    /// are words.
    @Test func whichPastesArePictures() throws {
        let png = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
                .representation(using: .png, properties: [:]))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-\(UUID().uuidString).png")
        try png.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let editor = page("One‸"), tv = editor.textView
        func pasted(_ words: String?, _ picture: Data?, _ file: URL? = nil) -> [PageImage] {
            let board = board("")
            board.clearContents()
            if let file { board.writeObjects([file as NSURL]) }
            if let words { board.setString(words, forType: .string) }
            if let picture { board.setData(picture, forType: .png) }
            return tv.pictures(on: board)
        }
        #expect(pasted(nil, png) == [])   // nobody saves it
        editor.savePicture = { _ in nil }
        #expect(pasted(nil, png) == [.data(png)])
        #expect(pasted("https://a.b/c.png", png) == [.data(png)])
        #expect(pasted("Words", png) == [])
        #expect(pasted("Words", nil) == [])
        #expect(pasted(nil, nil, file).count == 1)
        #expect(pasted(nil, nil, URL(fileURLWithPath: "/etc/hosts")) == [])
    }
}
