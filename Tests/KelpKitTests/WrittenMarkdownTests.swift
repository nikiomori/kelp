import AppKit
import Testing

@testable import AppTestKit
@testable import EditorKit
@testable import Markdown

/// Markdown as it's written, in the page's look (`CodeEditor.Face.written`).
extension OneAtATime {
    private static var windows: [NSWindow] = []

    private func written(_ text: String, width: CGFloat = 1400) throws -> EditorTextView {
        _ = NSApplication.shared
        let editor = CodeEditor(text: text, url: URL(fileURLWithPath: "/tmp/written.md"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 700), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = editor.view
        Self.windows.append(window)
        editor.view.layoutSubtreeIfNeeded()
        editor.face = .written
        let view = editor.textView
        view.layoutManager?.ensureLayout(for: try #require(view.textContainer))
        return view
    }

    /// The look of the first character of `words`.
    private func look(_ words: String, _ view: EditorTextView) -> (font: NSFont?, color: NSColor?) {
        let at = (view.string as NSString).range(of: words).location
        let look = view.textStorage?.attributes(at: at, effectiveRange: nil) ?? [:]
        return (look[.font] as? NSFont, look[.foregroundColor] as? NSColor)
    }

    /// Where the lines on screen that `words` run over are, and where the words start.
    private func place(_ words: String, _ view: EditorTextView) throws -> (x: CGFloat, lines: [NSRect]) {
        let lm = try #require(view.layoutManager), range = (view.string as NSString).range(of: words)
        try #require(range.length > 0)
        let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var lines: [NSRect] = []
        lm.enumerateLineFragments(forGlyphRange: glyphs) { line, used, _, _, _ in
            lines.append(NSRect(x: used.minX, y: line.minY, width: used.width, height: line.height))
        }
        let line = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        return (line.minX + lm.location(forGlyphAt: glyphs.location).x, lines)
    }

    /// Headings are large and bold words bold, the marks beside them grey and plain, and code stands in its own font.
    @Test func theMarksAreGreyAndTheWordsAreStyled() throws {
        let view = try written(
            "# Plan\n\nSome **bold** and `code` in [words](https://a.b).\n\n- [ ] Task\n\n```swift\nlet a\n```\n\n"
                + "Under\n===\n\n![alt](p.png) <br> $x$\n\n> [!NOTE]\n> Said\n")
        let page = view.page.look
        for (words, size, isBold) in [
            ("Plan", 24, true), ("Under", 24, true), ("Some", 16, false), ("bold", 16, true), ("Task", 16, false),
            ("Said", 16, false), ("$x$", 16, false)
        ] as [(String, CGFloat, Bool)] {
            let (font, color) = look(words, view)
            #expect(font?.pointSize == size && color == page.text, "\(words)")
            #expect(font?.fontDescriptor.symbolicTraits.contains(.bold) == isBold, "\(words)")
        }
        for marks in ["# P", "**b", "- [", "[ ]", "](h", "```s", "swift", "===", "](p", "<br>", "> [", "> S"] {
            let (font, color) = look(marks, view)
            #expect(color == page.mark && font?.fontDescriptor.symbolicTraits.contains(.bold) == false, "\(marks)")
        }
        #expect(look("words]", view).color == page.link && look("alt]", view).color == page.link)
        for code in ["code", "let a", "```s"] { #expect(look(code, view).font?.isFixedPitch == true, "\(code)") }
        #expect(look("===", view).font?.pointSize == 16)
    }

    /// A line the file's author broke stays whole past the page's column, while there's room; a longer one wraps at the
    /// column. In a pane a little too narrow the text starts further left, and in a small one it wraps at its edge.
    @Test func linesBrokenByHandAreNotBrokenAgain() throws {
        let broken = String(repeating: "word ", count: 21) + "end", long = String(repeating: "many ", count: 80) + "end"
        for (width, whole) in [(1400, true), (1100, true), (600, false)] as [(CGFloat, Bool)] {
            let view = try written(broken + "\n" + broken + "\n\n" + long + "\n", width: width)
            let first = try place(broken, view).lines, wrapped = try place(long, view).lines
            #expect((first.count == 1) == whole, "\(width)")
            if whole { #expect(first[0].width > PageLook.column) }
            #expect(wrapped.count > 2 && wrapped.allSatisfy { $0.maxX <= min(PageLook.column, width) })
            let page = max(16, ((view.bounds.width - PageLook.column) / 2).rounded())
            #expect(width == 1100 ? view.textContainerOrigin.x < page : view.textContainerOrigin.x == page)
        }
    }

    /// An item's further lines stand under its words, wrapped or broken by hand, at every depth.
    @Test func anItemHangsUnderItsWords() throws {
        let long = String(repeating: "many ", count: 60)
        for (mark, lead) in [
            ("- ", "  "), ("1. ", "   "), ("  - ", "    "), ("- [ ] ", ""), ("- [x] ", ""), ("> ", "> ")
        ] {
            let view = try written("- Top\n\(mark)Start \(long)\n\(lead)Next line\n")
            let start = try place("Start", view).x, wrapped = try place("Start " + long, view).lines
            #expect(wrapped.count > 1 && abs(wrapped[1].minX - start) < 1, "\(mark)")
            if !lead.isEmpty { #expect(try abs(place("Next", view).x - start) < 1, "\(mark)") }
        }
    }

    /// A box is as wide as it's written, the space inside an empty one too.
    @Test func aBoxIsAsWideAsItsWritten() throws {
        let view = try written("- [ ] Open\n- [x] Done\n")
        #expect(try place("Open", view).x < place("Done", view).x)
    }

    /// The bars of a table stand under each other, with styles in its cells; lines of text are as high as the page's,
    /// and a block of code's as its code's.
    @Test func aTableLinesUp() throws {
        let view = try written("| Aa     | B |\n|--------|---|\n| **a**  | 1 |\n| `code` | 2 |\n\n```\na\n```\n\nEnd\n")
        let bars = try ["| B", "|---|\n", "| 1", "| 2"].map { try place($0, view).x }
        #expect(bars.allSatisfy { abs($0 - bars[0]) < 0.5 })
        let sizes = view.page.look.sizes
        for (words, height) in [("Aa", sizes.line), ("End", sizes.line), ("a\n```", sizes.codeLine)] {
            #expect(try place(words, view).lines[0].height == height, "\(words)")
        }
        #expect(view.layoutManager?.extraLineFragmentRect.height == sizes.line)
    }

    /// What's typed changes the look of its own paragraph, as it does with nothing but the text in the file; ⌘Z takes
    /// both back.
    @Test func typingStylesWhatItChanges() throws {
        let text = "One\n\nTwo\n\nThree\n", view = try written(text)
        func type(_ words: String, at location: Int) {
            view.setSelectedRange(NSRange(location: location, length: 0))
            view.insertText(words, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        type("## ", at: 5)
        #expect(view.string == "One\n\n## Two\n\nThree\n")
        #expect(look("Two", view).font?.pointSize == 19.2 && look("## ", view).color == view.page.look.mark)
        #expect(look("One", view).font?.pointSize == 16 && look("Three", view).font?.pointSize == 16)
        type("```\n", at: 0)   // all of it is code until the block is closed
        #expect(look("Three", view).font?.isFixedPitch == true)
        view.undoManager?.undo()
        view.undoManager?.undo()
        #expect(view.string == text && look("Two", view).font?.pointSize == 16)
        view.setCursors([NSRange(location: 0, length: 0), NSRange(location: 5, length: 0)])
        view.insertText("- ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "- One\n\n- Two\n\nThree\n" && view.cursors.count == 2)
    }

    /// The faces turn into each other with nothing left of the one before, and the caret where it was.
    @Test func theFacesTurnIntoEachOther() throws {
        let view = try written("# Plan\n\nSome `code` here\n" + String(repeating: "\nMore\n", count: 90)),
            editor = try #require(view.editor)
        view.setSelectedRange(NSRange(location: 12, length: 0))
        for face in [CodeEditor.Face.code, .written, .page, .code, .page, .written] {
            editor.face = face
            #expect(editor.face == face && view.selectedRange().location == 12)
            #expect(look("Plan", view).font == (face == .code ? CodeEditor.font : view.page.look.font(.heading(1))))
            #expect(look("# ", view).font?.pointSize == (face == .code ? CodeEditor.font.pointSize : 24))
            let ground = view.textStorage?.attribute(PageKey.codeGround, at: 14, effectiveRange: nil)
            #expect((ground != nil) == (face == .written))
            #expect(view.visibleRect.minY == 0)   // at its top, it stays there
        }
    }
}
