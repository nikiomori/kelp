import AppKit
import Foundation
import Markdown
import Testing

@testable import AppTestKit
@testable import EditorKit

/// Where a page's lines stand after a change: only the rows that changed are laid out again, and the others have to be
/// where a page opened with that text has them.
extension PageEditingTests {
    /// Counts the paragraphs that are laid out, and those of them laid out in the middle of a change.
    private final class Typesetter: NSATSTypesetter {
        var paragraphs = 0, early = 0
        override func layoutParagraph(at origin: UnsafeMutablePointer<NSPoint>) -> Int {
            paragraphs += 1
            if (layoutManager as? EditorLayoutManager)?.isHeld == true { early += 1 }
            return super.layoutParagraph(at: origin)
        }
    }
    /// The layout is there again: a new typesetter throws it away.
    private func count(_ editor: CodeEditor) throws -> Typesetter {
        let typesetter = Typesetter(), lm = try #require(editor.textView.layoutManager)
        lm.typesetter = typesetter
        lm.ensureLayout(for: try #require(editor.textView.textContainer))
        return typesetter
    }

    /// A long page took up to 45 ms a key near its top: all of it was laid out again.
    @Test(arguments: [CodeEditor.Face.page, .written])
    func aKeyLaysOutItsOwnRows(face: CodeEditor.Face) throws {
        let parts = (0..<100).map { "## Part \($0)\n\nSome words of it.\n" }.joined(separator: "\n")
        let editor = page("# Plan\n\nOne‸ two\n\n\(parts)"), view = editor.textView
        editor.face = face
        let typesetter = try count(editor)
        #expect(typesetter.paragraphs > 200)
        let last = view.lineRect(at: view.length - 2).minY
        for key in ["x", "\n", "⌫", "- ", "\n", String(repeating: "words ", count: 30)] {
            typesetter.paragraphs = 0
            press(key, in: editor)
            view.layoutManager?.ensureLayout(for: try #require(view.textContainer))
            #expect((1...12 * key.count).contains(typesetter.paragraphs), "\(key)")
        }
        #expect(view.lineRect(at: view.length - 2).minY > last + 50)   // and what's under them moved
    }

    /// A tab is filled before it has a size: its page waits for its width.
    @Test func aPageWithoutAWidthIsntLaidOut() throws {
        let editor = CodeEditor(
            text: String(repeating: "Some words\n\n", count: 40), url: URL(fileURLWithPath: "/tmp/page.md"))
        let typesetter = try count(editor)
        typesetter.paragraphs = 0
        editor.face = .page
        #expect(typesetter.paragraphs < 5)   // the caret's
    }

    /// A text that's all new, or shown in the other way, is laid out once, not again for each thing that's set in it.
    @Test func aNewTextIsLaidOutOnce() async throws {
        let parts = (0..<100).map { "Part \($0) \(String(repeating: "of the words ", count: 30))\n\n" }.joined()
        let editor = try await drawnPage(parts + Self.table), view = editor.textView, typesetter = try count(editor)
        defer { view.window?.orderOut(nil) }
        let changes: [(String, () -> Void)] = [
            ("new", { editor.setText(editor.text.replacingOccurrences(of: "o", with: "a")) }),
            ("Markdown", { editor.face = .written }), ("the page", { editor.face = .page })
        ]
        for (name, change) in changes {
            typesetter.paragraphs = 0
            change()
            view.layoutManager?.ensureLayout(for: try #require(view.textContainer))
            let done = typesetter.paragraphs
            typesetter.paragraphs = 0
            view.relayOut(NSRange(location: 0, length: view.length))
            #expect(done < typesetter.paragraphs * 3 / 2, "\(name)")
        }
    }

    /// Nothing is laid out in the middle of a change, when not all glyphs are there: those lines would stay so. Once
    /// it's done it's laid out and drawn.
    @Test func aChangeIsLaidOutOnceItsDone() async throws {
        let editor = try await drawnPage("Some words\n\n\(Self.table)\n\nMore **words**\n\nThe end"),
            view = editor.textView, typesetter = try count(editor)
        defer { view.window?.orderOut(nil) }
        let all = { ["o", "e"].map { (view.string as NSString).range(of: $0) }.sorted { $0.location < $1.location } }
        let here = NSRange(location: NSNotFound, length: 0), one = NSRange(location: 1, length: 0)
        let changes: [(String, () -> Void)] = [
            ("a key", { self.press("x", in: editor) }), ("Return", { self.press("\n", in: editor) }),
            ("Delete", { self.press("⌫", in: editor) }), ("undo", { view.undoManager?.undo() }),
            ("a composed letter", { view.setMarkedText("か", selectedRange: one, replacementRange: here) }),
            ("taken", { view.insertText("仮", replacementRange: here) }),
            ("Replace All", { view.replace(all(), with: ["a", "i"], keep: true) }),
            ("from disk", { editor.setText(editor.text.replacingOccurrences(of: "words", with: "more words")) }),
            ("a cell", { view.open(view.page.map.rows.first { view.page.isDrawn($0) }) }),
            ("a key in a cell", { self.press("x", in: editor) })
        ]
        for (name, change) in changes {
            if view.page.opened == nil, !view.hasMarkedText() {
                view.setSelectedRange(NSRange(location: view.length, length: 0))
            }
            view.window?.displayIfNeeded()
            CATransaction.flush()   // draws it
            typesetter.early = 0
            typesetter.paragraphs = 0
            change()
            #expect(typesetter.early == 0 && typesetter.paragraphs > 0 && view.layer?.needsDisplay() == true, "\(name)")
        }
    }

    /// The layout manager makes its glyphs in blocks of 8,192 characters. When a table's Markdown ran from one into the
    /// next, words after it were taken into its line, and stayed gone.
    @Test(arguments: [224, 227, 230, 233, 236, 239, 242])
    func wordsAfterALongTableStandUnderIt(paragraphs: Int) async throws {
        let table = "| Part | Who |\n|---|---|\n" + String(repeating: "| Copy | Anna |\n", count: 60)
        let words = (10..<50).map { "Words \($0)" }
        let above = String(repeating: "Some words that stand over it.\n\n", count: paragraphs)
        let editor = try await drawnPage(above + table + "\n" + words.joined(separator: "\n\n")), view = editor.textView
        defer { view.window?.orderOut(nil) }
        for face in [CodeEditor.Face.page, .written, .page] {
            editor.face = face
            try await view.page.pictures.task?.value
            let tops = words.map { view.lineRect(at: (view.string as NSString).range(of: $0).location).minY }
            #expect(zip(tops, tops.dropFirst()).allSatisfy { $0 < $1 }, "\(face)")
        }
    }

    /// The same after Replace All, with such a table on screen.
    @Test(arguments: [160, 400]) func wordsAfterALongTableStandUnderItOnceReplaced(rows: Int) async throws {
        let table =
            "| Part | Who |\n|---|---|\n" + (0..<rows).map { "| `part\($0)` | does the **\($0)th** thing |\n" }.joined()
        let above = String(repeating: "Some words that stand over it.\n\n", count: 20)
        let editor = try await drawnPage("\(above)\(table)\nMore words\n\nThe end"), view = editor.textView
        defer { view.window?.orderOut(nil) }
        let tops = {
            ["Some", "More", "The end"].map { view.lineRect(at: (view.string as NSString).range(of: $0).location).minY }
        }
        let before = tops(), height = view.frame.height
        let found = view.string.ranges(of: "words").map { NSRange($0, in: view.string) }
        view.replace(found, with: found.map { _ in "longer words" }, keep: true)   // as the find bar does it
        #expect(tops() == before && view.frame.height == height)
    }

    /// Open, a long table with marks in its cells had the glyphs after it made again as it was left: the words under it
    /// were gone, and the page ended above them.
    @Test(arguments: [100, 120]) func wordsStandUnderALongTableThatWasOpen(rows: Int) async throws {
        let table = "| Part | Who |\n|---|---|\n" + (0..<rows).map { "| Copy \($0) | **Anna** |\n" }.joined()
        let words = (0..<40).map { "Words \($0)" }.joined(separator: "\n\n")
        let editor = try await drawnPage("Up\n\n\(table)\nBetween\n\n\(table)\n\(words)"), view = editor.textView
        defer { view.window?.orderOut(nil) }
        let drawn = lines(view), height = view.frame.height
        for table in view.page.map.rows where table.kind == .object(.table) {   // from one to the next
            view.setSelectedRange(NSRange(location: table.text.location + 2, length: 0))
            view.openAtCaret()
            #expect(view.page.opened?.location == table.text.location)
        }
        view.open(nil)
        #expect(lines(view) == drawn && view.frame.height == height)
    }

    private static let table = "| Part | Who |\n|---|---|\n| Copy | Anna |\n| Demo | Tom |"

    /// A page with what's drawn on it there, on screen (never seen: unseen.c): only there it's laid out as it changes.
    private func drawnPage(_ marked: String) async throws -> CodeEditor {
        let editor = page(marked)
        editor.textView.window?.orderFront(nil)
        editor.drawObjects = PageWork.draw
        try await editor.textView.page.pictures.task?.value
        return editor
    }

    /// A click from one table into the next draws the first again, as high as it was.
    @Test func aTableLeftForAnotherIsDrawnAgain() async throws {
        let editor = try await drawnPage("Up\n\n\(Self.table)\n\nWords\n\n\(Self.table)\n\nDown"),
            view = editor.textView
        defer { view.window?.orderOut(nil) }
        let drawn = lines(view), tables = view.page.map.rows.filter { $0.kind == .object(.table) }
        let height = view.lineRect(at: tables[0].text.location).height
        for table in tables {
            let frame = editor.pictureFrame(
                table, view.page.pictures.shown.first { $0.at == table.text.location }?.picture)
            #expect(try click(editor, at: NSPoint(x: frame.minX + 20, y: frame.minY + 10)))
            #expect(view.page.opened?.location == table.text.location)
        }
        #expect(view.lineRect(at: tables[0].text.location).height == height)
        view.open(nil)
        #expect(lines(view) == drawn)
    }

    /// What was pasted into something open is drawn too once it's left: all of it, not only what was open before.
    @Test func whatWasPastedIntoSomethingOpenIsDrawn() async throws {
        let editor = try await drawnPage("Up\n\n<p>One</p>\n\nDown"), view = editor.textView
        defer { view.window?.orderOut(nil) }
        let open = try #require(view.page.map.rows.first { view.page.isDrawn($0) })
        view.open(open)
        view.setSelectedRange(NSRange(location: open.text.location + 6, length: 0))
        view.insertText("</p>\n\n\(Self.table)\n\n<p>Two</p>\n\n<p>", replacementRange: view.selectedRange())
        view.open(nil)
        try await view.page.pictures.task?.value
        let looks = NSAttributedString(attributedString: try #require(view.textStorage)), now = lines(view)
        editor.face = .written
        editor.face = .page   // all of it anew
        #expect(view.textStorage?.isEqual(to: looks) == true)
        #expect(lines(view) == now)
    }

    /// Something opened by a selection and deleted leaves no room behind. The caret moves before the edit is done.
    @Test func whatsDeletedWhileOpenLeavesNoRoom() async throws {
        let html = "<p>\n\(String(repeating: "One\n", count: 20))</p>"
        let editor = try await drawnPage("Up\n\n\(html)\n\n\(String(repeating: "Some words\n\n", count: 40))")
        let view = editor.textView, open = try #require(view.page.map.rows.first { view.page.isDrawn($0) })
        defer { view.window?.orderOut(nil) }
        view.setSelectedRange(open.text)
        #expect(view.page.opened == open.text)
        view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        let height = view.frame.height
        view.relayOut(NSRange(location: 0, length: view.length))
        view.sizeToFit()
        #expect(view.frame.height == height)
    }

    /// Letters an input method is still composing leave what's drawn under them where it is, and as high.
    @Test func whatsDrawnStaysWhileALetterIsComposed() async throws {
        let editor = try await drawnPage("Up‸\n\n\(Self.table)\n\nDown"), view = editor.textView
        defer { view.window?.orderOut(nil) }
        let place = { view.lineRect(at: (view.string as NSString).range(of: "| Part").location) }, before = place()
        view.setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.hasMarkedText())
        #expect(place() == before)
        view.unmarkText()
        #expect(place() == before)
    }

    /// The page grows with the letters an input method composes at its end, and they stay in sight. Taken back, they
    /// leave no room behind.
    @Test(arguments: [CodeEditor.Face.page, .written])
    func thePageGrowsWithComposedLetters(face: CodeEditor.Face) async throws {
        let editor = try await drawnPage(String(repeating: "Some words\n\n", count: 40) + "- the end"),
            view = editor.textView, here = NSRange(location: NSNotFound, length: 0)
        defer { view.window?.orderOut(nil) }
        editor.face = face
        view.doCommand(by: #selector(NSResponder.moveToEndOfDocument(_:)))
        let height = view.frame.height
        for count in stride(from: 5, through: 150, by: 5) {
            view.setMarkedText(
                String(repeating: "漢字 ", count: count), selectedRange: NSRange(location: 3 * count, length: 0),
                replacementRange: here)
            let caret = view.caretRect(at: view.selectedRange().location)
            #expect(view.visibleRect.contains(NSPoint(x: caret.midX, y: caret.midY)), "\(count)")
        }
        #expect(view.frame.height > height)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: here)
        #expect(view.frame.height == height)
    }

    /// The page stays where it is when something on screen changes, by hand or on disk: here in a table, of which the
    /// rows over the screen are laid out again too.
    @Test func aChangeOnScreenLeavesThePageInPlace() async throws {
        let rows = (10..<90).map { "| Copy \($0) | Anna |" }.joined(separator: "\n")
        let editor = try await drawnPage("Some words\n\n| Part | Who |\n|---|---|\n\(rows)\n\nThe end"),
            view = editor.textView
        defer { view.window?.orderOut(nil) }
        view.open(view.page.map.rows.first { view.page.isDrawn($0) })
        let caret = (view.string as NSString).range(of: "Copy 50")
        view.setSelectedRange(NSRange(location: NSMaxRange(caret), length: 0))
        view.scroll(NSPoint(x: 0, y: view.lineRect(at: caret.location).minY - 300))
        view.displayIfNeeded()
        let top = view.visibleRect.minY
        #expect(top > 300)
        for key in ["x", " y", "⌫", "\n", "\t"] {
            press(key, in: editor)
            #expect(view.visibleRect.minY == top, "\(key)")
        }
        for words in ["Copy 45", "Copy 52"] {
            editor.setText(editor.text.replacingOccurrences(of: words, with: "\(words) from an agent"))
            #expect(view.visibleRect.minY == top, "\(words)")
        }
    }

    /// Everything done on a page, and in its Markdown: the lines stand as if it had been opened with that text.
    @Test(arguments: [CodeEditor.Face.page, .written])
    func linesStandAsOnAPageOpenedAnew(face: CodeEditor.Face) async throws {
        let editor = try await drawnPage(PageWork.text)
        defer { editor.view.window?.orderOut(nil) }
        editor.face = face
        var work = PageWork(editor) { width in
            editor.view.window?.setContentSize(NSSize(width: width, height: 600))
            editor.view.window?.layoutIfNeeded()
        }
        try await work.check(steps: 120)
    }
}

/// Where the lines of `view` stand.
@MainActor private func lines(_ view: EditorTextView) -> [NSRect] {
    guard let lm = view.layoutManager else { return [] }
    var lines = lm.extraLineFragmentRect.isEmpty ? [] : [lm.extraLineFragmentRect]
    lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { line, _, _, _, _ in
        lines.append(line)
    }
    return lines
}

/// Work on a page, the same each time it's done: typing, deleting, pasting, taking back, opening what's drawn.
@MainActor
struct PageWork {
    static let text = """
        # Plan

        Some **bold** words that go on over more than one line of the page, with a [link](https://a.b) and `code`.

        - one
          - in it
        - [ ] a task

        > Said by someone, who had a lot of words for it and took more than one line to say them all in.

        ```swift
        let a = 1

        let b = 2
        ```

        | Part | Who |
        |---|---|
        | Copy | Anna |
        | Demo | Tom |

        1. first
        2. second

        ---

        $$
        x = 1
        $$

        ## The end

        """

    /// What's drawn, as high as it has lines.
    static func draw(_ objects: [PageObject]) -> [PageObject: PagePicture] {
        objects.reduce(into: [:]) { made, object in
            let lines = object.source.split(separator: "\n").count
            made[object] = PagePicture(
                image: NSImage(), size: NSSize(width: min(300, object.width), height: CGFloat(lines) * 27))
        }
    }

    private let editor: CodeEditor, widen: (CGFloat) -> Void
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    init(_ editor: CodeEditor, widen: @escaping (CGFloat) -> Void) {
        self.editor = editor
        self.widen = widen
    }

    mutating func check(steps: Int) async throws {
        let view = editor.textView, face = editor.face
        for step in 0..<steps {
            let name = self.step()
            editor.face = face
            try await view.page.pictures.task?.value
            let now = lines(view), height = view.frame.height
            view.relayOut(NSRange(location: 0, length: view.length))
            view.sizeToFit()
            view.fitField()
            #expect(now == lines(view), "step \(step), \(name)")
            #expect(abs(height - view.frame.height) <= 1, "step \(step), \(name)")
        }
    }

    private mutating func random(_ below: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(max(1, below)))
    }

    private mutating func step() -> String {
        let view = editor.textView, at = random(view.length + 1), here = NSRange(location: NSNotFound, length: 0)
        view.setSelectedRange(NSRange(location: at, length: 0))
        switch random(11) {
        case 0:
            view.insertText("abc", replacementRange: here)
            return "letters"
        case 1:
            view.insertText(String(repeating: "words ", count: 1 + random(40)), replacementRange: here)
            return "a sentence"
        case 2:
            view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            return "Return"
        case 3:
            for _ in 0...random(5) { view.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
            return "Delete"
        case 4:
            view.setSelectedRange(NSRange(location: at, length: min(random(200), view.length - at)))
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            return "a part deleted"
        case 5:
            view.insertText("\n\n# More\n\n- one\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n", replacementRange: here)
            return "blocks pasted"
        case 6:
            view.undoManager?.undo()
            return "undo"
        case 7:
            let drawn = view.page.map.rows.filter(view.page.isDrawn)
            guard !drawn.isEmpty else { return "nothing drawn" }
            view.setSelectedRange(NSRange(location: drawn[random(drawn.count)].text.location, length: 0))
            view.openAtCaret()
            return "opened"
        case 8:
            guard !editor.isField else { return "not turned" }
            editor.face = editor.face == .page ? .written : .page
            return "turned"
        case 9:
            let place = NSRange(location: at, length: 0)
            editor.setText((editor.text as NSString).replacingCharacters(in: place, with: "\n\nFrom an agent\n\n"))
            return "changed on disk"
        default:
            widen(CGFloat(400 + random(900)))
            return "another width"
        }
    }
}
