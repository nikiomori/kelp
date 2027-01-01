import AppKit
import Foundation
import Markdown
import TestSupport
import Testing

@testable import AppTestKit
@testable import EditorKit

/// Keys typed on a Markdown page: a real editor, shown as its page.
@MainActor
struct PageEditingTests {
    /// Windows the editors sit in: kept, as a view only holds its window weakly.
    private static var windows: [NSWindow] = []

    /// An editor on its page; `‸` in the text is the caret.
    func page(_ marked: String, width: CGFloat = 900, height: CGFloat = 600) -> CodeEditor {
        _ = NSApplication.shared
        let at = (marked as NSString).range(of: "‸")
        let editor = CodeEditor(
            text: marked.replacingOccurrences(of: "‸", with: ""), url: URL(fileURLWithPath: "/tmp/page.md"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered,
            defer: true)
        window.contentView = editor.view
        Self.windows.append(window)
        editor.view.layoutSubtreeIfNeeded()
        editor.face = .page
        window.makeFirstResponder(editor.textView)
        if at.length > 0 { editor.textView.setSelectedRange(NSRange(location: at.location, length: 0)) }
        return editor
    }

    private static let commands: [Character: Selector] = [
        "\n": #selector(NSResponder.insertNewline(_:)), "⏎": #selector(NSResponder.insertLineBreak(_:)),
        "\t": #selector(NSResponder.insertTab(_:)), "⇤": #selector(NSResponder.insertBacktab(_:)),
        "⌫": #selector(NSResponder.deleteBackward(_:)), "⌦": #selector(NSResponder.deleteForward(_:)),
        "⌥": #selector(NSResponder.deleteWordBackward(_:)), "←": #selector(NSResponder.moveLeft(_:)),
        "→": #selector(NSResponder.moveRight(_:)), "↑": #selector(NSResponder.moveUp(_:)),
        "↓": #selector(NSResponder.moveDown(_:)), "⇢": #selector(NSResponder.moveRightAndModifySelection(_:)),
        "⇠": #selector(NSResponder.moveLeftAndModifySelection(_:)), "⇥": #selector(NSResponder.moveToEndOfLine(_:)),
        "»": #selector(NSResponder.moveWordRight(_:)), "«": #selector(NSResponder.moveWordLeft(_:)),
        "↤": #selector(NSResponder.moveToLeftEndOfLine(_:)), "↦": #selector(NSResponder.moveToRightEndOfLine(_:)),
        "⇱": #selector(NSResponder.moveToBeginningOfParagraph(_:)),
        "⇲": #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)),
        "⇞": #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)),
        "⌘": #selector(NSResponder.deleteToBeginningOfLine(_:))
    ]

    func press(_ keys: String, in editor: CodeEditor) {
        for key in keys {
            if let command = Self.commands[key] {
                editor.textView.doCommand(by: command)
            } else {
                editor.textView.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
    }

    func marked(_ editor: CodeEditor) -> String {
        let at = editor.selectedRange
        let text = (editor.text as NSString).replacingCharacters(
            in: NSRange(location: NSMaxRange(at), length: 0), with: "‸")
        return at.length == 0
            ? text
            : (text as NSString).replacingCharacters(
                in: NSRange(location: at.location, length: 0), with: "‹")
    }

    /// What typing on the page writes in the file.
    @Test func keysChangeTheMarkdown() {
        let rows: [(start: String, keys: String, end: String)] = [
            // points 6 and 7: marks turn into what they mean, and lists go on by themselves
            ("‸", "# Plan\nWords", "# Plan\n\nWords‸"),
            ("‸", "- one\ntwo\n\nWords", "- one\n- two\n\nWords‸"),
            ("‸", "[] Record\nSend", "- [ ] Record\n- [ ] Send‸"),
            ("‸", "1. one\ntwo\n\tin\n⇤three", "1. one\n2. two\n   1. in\n3. three‸"),
            ("‸", "> said\n\nWords", "> said\n\nWords‸"),
            ("‸", "```let a\nlet b", "```\nlet a\nlet b‸\n```"),
            ("‸", "---Words", "---\n\nWords‸"),
            // styles
            ("‸", "a **b** c", "a **b** c‸"),
            ("on **March 14**‸.", "th", "on **March 14**th‸."),
            ("on **March 14‸**.", "th", "on **March 14th‸**."),
            ("**ab‸**", "⌫⌫c", "c‸"),
            // the caret goes past hidden marks in one step
            ("a‸ **b** c", "→→→x", "a **b** x‸c"),
            ("a **b** c‸", "←←←x", "a x‸**b** c"),
            ("a **b‸** c", "→x", "a **b** x‸c"),
            ("a **b‸** c", "←x", "a x‸**b** c"),
            ("a **b‸** c\n\nd **e** f", "↓x", "a **b** c\n\nd **ex‸** f"),
            ("a **b‸** c", "⇥x", "a **b** cx‸"),
            ("a `b‸` c", "→x", "a `b`x‸ c"),
            ("one **two‸** six", "⇢⇢⌫", "one **two‸**ix"),
            ("one **two‸** six", "⇢⇢⇠⇠⇠⌫", "one **tw‸** six"),
            ("one **two‸** six", "»x", "one **two** sixx‸"),
            ("one **two‸** six", "«x", "one x‸**two** six"),
            ("- one\n- ‸two", "←x", "- onex‸\n- two"),
            ("- one‸\n- two", "→x", "- one\n- x‸two"),
            ("# One\n\n‸two", "↑x", "# x‸One\n\ntwo"),
            // a line's edge is in the row it's in, whatever marks the next one starts with
            ("o‸ne\n\n# Two", "↦x", "onex‸\n\n# Two"),
            ("- o‸ne\n- **two**", "↦x", "- onex‸\n- **two**"),
            ("one ‸two\n\n# Three", "⇢⇢↦x", "one twox‸\n\n# Three"),
            ("o‸ne\n\n# Two", "⇲⌫", "o‸\n\n# Two"),
            ("one\n\n# Tw‸o", "⇱⇱x", "one\n\n# x‸Two"),
            ("- one\n- tw‸o", "⇱x", "- one\n- x‸two"),
            ("one\n\n# Tw‸o", "⇞x", "one\n\n# x‸o"),
            ("one\n\n# ‸Two", "⇞⇞x", "x‸\n\n# Two"),
            ("```\na\nb‸c\nd\n```\n\nEnd", "↦x⇱y", "```\na\ny‸bcx\nd\n```\n\nEnd"),
            // deleting
            ("one\n\ntwo‸", "⌫⌫⌫⌫", "one‸"),
            // in a block shown as its Markdown the word goes, and not the block
            ("<p>one two‸</p>", "⌥", "<p>one ‸</p>"),
            ("# Plan\n\n‸Words", "⌫", "# Plan‸Words"),
            ("- one\n- ‸two", "⌫", "- one\n\n‸two"),
            ("one two‸", "⌥", "one ‸"),
            ("a [the link](https://a.b)‸ c", "⌥", "a [the ‸](https://a.b) c"),
            ("one‸", "⏎two", "one\\\ntwo‸")
        ]
        for row in rows {
            let editor = page(row.start)
            press(row.keys, in: editor)
            #expect(marked(editor) == row.end, "\(row.start) + \(row.keys)")
        }
    }
}

/// The mouse, the clipboard and the page around the keys.
extension PageEditingTests {
    func board(_ text: String) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("kelp.test.page.\(UUID().uuidString)"))
        board.clearContents()
        board.setString(text, forType: .string)
        return board
    }

    private func select(_ words: String, in editor: CodeEditor) {
        editor.textView.setSelectedRange((editor.text as NSString).range(of: words))
    }

    func click(_ editor: CodeEditor, at point: NSPoint, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
        let tv = editor.textView
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: tv.convert(point, to: nil), modifierFlags: flags, timestamp: 0,
                windowNumber: tv.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return tv.clickOnPage(event)
    }

    /// Pasted text goes where the caret is as the page reads: items into a list, plain words into words, and an address
    /// over words makes them a link.
    @Test func pastingWritesOnThePage() {
        let rows: [(start: String, selected: String, pasted: String, end: String)] = [
            ("See the canvas now", "the canvas", "https://a.b/c", "See [the canvas](https://a.b/c) now"),
            ("See the canvas now", "the canvas", "a board", "See a board now"),
            ("One‸", "", " two", "One two"), ("‸", "", "# Plan\n\n- One\n", "# Plan\n\n- One"),
            ("- One‸", "", "\n- Two", "- One\n- Two"),
            ("- One‸\n- Four", "", "- Two\n- Three\n", "- One\n- Two\n- Three\n- Four"),
            ("- ‸", "", "- One\n- Two", "- One\n- Two"), ("- One‸", "", " and\nmore", "- One and\n  more"),
            ("Words‸\n\nEnd", "", "- One\n- Two", "Words\n\n- One\n- Two\n\nEnd"),
            ("Some **words‸**", "", "# Plan\nMore", "Some **words**\n\n# Plan\nMore"),
            ("> said‸", "", "- One\n- Two", "> said\n>\n> - One\n> - Two"),
            ("```\nlet a‸\n```", "", "\n- b", "```\nlet a\n- b\n```")
        ]
        for row in rows {
            let editor = page(row.start)
            if !row.selected.isEmpty { select(row.selected, in: editor) }
            editor.textView.pasteboard = board(row.pasted)
            editor.textView.paste(nil)
            #expect(editor.text == row.end, "\(row.start) + \(row.pasted)")
        }
    }

    @Test func copyingTakesTheMarkdown() {
        let rows: [(text: String, from: String, to: String, copied: String)] = [
            ("on **March 14** we", "14", "we", "**14** we"), ("# Plan\n\nWords", "Plan", "Words", "# Plan\n\nWords"),
            ("- one\n- two", "one", "two", "- one\n- two"),
            ("a [link](https://a.b) c", "link", "link", "[link](https://a.b)")
        ]
        for row in rows {
            let editor = page(row.text), text = row.text as NSString
            editor.textView.pasteboard = board("")
            editor.textView.setSelectedRange(NSUnionRange(text.range(of: row.from), text.range(of: row.to)))
            editor.textView.copy(nil)
            #expect(editor.textView.pasteboard.string(forType: .string) == row.copied, "\(row.text)")
            #expect(editor.text == row.text)
        }
    }

    /// A click on a box ticks it and leaves the caret where it was.
    @Test func aClickTicksABox() throws {
        let editor = page("- [ ] One\n- [x] Two\n\nWords‸"), tv = editor.textView
        let rows = tv.page.map.rows, caret = tv.selectedRange()
        for (row, text) in [
            (rows[0], "- [x] One\n- [x] Two\n\nWords"), (rows[1], "- [x] One\n- [ ] Two\n\nWords")
        ] {
            let box = tv.boxFrame(row)
            #expect(try click(editor, at: NSPoint(x: box.midX, y: box.midY)))
            #expect(editor.text == text)
            #expect(tv.selectedRange() == caret)
        }
        #expect(try !click(editor, at: NSPoint(x: tv.bounds.midX, y: tv.caretRect(at: caret.location).midY)))
    }

    /// ⌘-click opens a link; the caret in one shows its card, which changes the address or takes the link off.
    @Test func aLinkHasItsCard() throws {
        let editor = page("See [the canvas](https://a.b/c) now"), tv = editor.textView
        var opened: [String] = []
        editor.onLink = { opened.append($0) }
        let word = tv.caretRect(at: 8)
        #expect(try click(editor, at: NSPoint(x: word.minX + 2, y: word.midY), .command))
        #expect(opened == ["https://a.b/c"])
        #expect(tv.linkCard?.isHidden != false)
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        press("→→", in: editor)
        let card = try #require(tv.linkCard)
        #expect(!card.isHidden && card.address == "https://a.b/c")
        #expect(card.frame.minY >= tv.lineRect(at: 6).maxY)
        let field = card.field
        #expect(field.stringValue == "a.b/c")
        field.stringValue = "d.e"
        _ = card.control(field, textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(editor.text == "See [the canvas](https://d.e) now")
        #expect(card.isHidden)
        press("→", in: editor)
        #expect(!card.isHidden)
        field.stringValue = ""
        _ = card.control(field, textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(editor.text == "See the canvas now")
        #expect(card.isHidden)
    }

    /// Styles from the buttons and the menu: on the words selected, and on what's typed next.
    @Test func stylesGoOnTheWords() {
        let editor = page("on March 14 we")
        select("March 14", in: editor)
        editor.toggle(.bold)
        #expect(editor.text == "on **March 14** we")
        editor.toggle(.italic)
        #expect(editor.text == "on **_March 14_** we")
        editor.toggle(.bold)
        #expect(editor.text == "on _March 14_ we")
        let typing = page("a ‸")
        typing.toggle(.bold)
        press("b", in: typing)
        typing.toggle(.bold)
        press(" c", in: typing)
        #expect(typing.text == "a **b** c")
    }

    /// ⌘Z takes the page's changes back, and the page shows the text as it is again.
    @Test func undoTakesTheChangeBack() {
        let editor = page("- one‸"), before = editor.text
        editor.textView.breakUndoCoalescing()
        press("\n", in: editor)
        #expect(editor.text == "- one\n- ")
        editor.textView.undoManager?.undo()
        #expect(editor.text == before)
        #expect(editor.textView.page.map == PageMap(before))
    }

    /// The page turns to its Markdown and back with the caret at the same word and the text as it was.
    @Test func turningThePageKeepsTheCaret() {
        let editor = page("# Plan\n\nThe **old‸** words\n"), at = editor.selectedRange
        editor.face = .code
        #expect(editor.selectedRange == at)
        #expect(editor.textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == CodeEditor.font)
        editor.face = .page
        #expect(editor.selectedRange == at)
        #expect(editor.text == "# Plan\n\nThe **old** words\n")
    }

    /// Only what changed is styled again: after any typing the page looks as one opened with that text.
    @Test func aPageTypedOnLooksLikeAFreshOne() {
        for (start, keys) in [
            ("‸", "# Plan\nWords **bold** and `code`\n- one\n\ttwo\n\n\n> said\n\nEnd"),
            ("One\n\n‸Two\n\nThree", "⌫⌫\n"), ("- one\n- two‸\n- three", "\n\n"),
            ("```\nlet a‸\n```\n\nAfter", "\nlet b"), ("A *b‸* c\n\n- [ ] d", "⌫⌫e\n"),
            ("| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter‸", "\nMore")
        ] {
            let typed = page(start)
            press(keys, in: typed)
            let fresh = page(typed.text)
            #expect(typed.textView.page.map == fresh.textView.page.map, "\(start)")
            let (one, two) = (typed.textView.textStorage, fresh.textView.textStorage)
            #expect(one?.isEqual(to: two ?? NSTextStorage()) == true, "\(start) + \(keys)")
            #expect(typed.textView.frame.height == fresh.textView.frame.height, "\(start) + \(keys)")
        }
    }

    /// Text changed under the page (an agent's edit) shows as it reads now.
    @Test func aChangeFromOutsideShows() {
        let editor = page("# Plan\n\nOld words‸\n")
        editor.setText("# Plan\n\n- Old words\n- New ones\n")
        #expect(editor.textView.page.map == PageMap(editor.text))
        #expect(
            editor.textView.textStorage?.isEqual(to: page(editor.text).textView.textStorage ?? NSTextStorage()) == true)
    }

    /// Pictures and HTML show as Markdown until something draws them; then a click opens one, and leaving closes it.
    @Test func aPictureIsDrawnAndOpens() async throws {
        let editor = page("Before‸\n\n![a](b.png)\n\nAfter"), tv = editor.textView
        let row = tv.page.map.rows[1]
        #expect(!tv.page.isDrawn(row))
        editor.drawObjects = { objects in
            Dictionary(
                uniqueKeysWithValues: objects.map {
                    (
                        $0,
                        PagePicture(
                            image: NSImage(size: NSSize(width: 200, height: 90)), size: NSSize(width: 200, height: 90),
                            links: [])
                    )
                })
        }
        #expect(try await waitFor(3) { tv.page.isDrawn(row) && tv.lineRect(at: row.text.location).height >= 90 })
        #expect(
            try click(editor, at: NSPoint(x: tv.textContainerOrigin.x + 20, y: tv.lineRect(at: row.text.location).midY))
        )
        #expect(tv.page.isOpen(tv.page.map.rows[1]))
        #expect(tv.selectedRange().location == row.text.location)
        press("x", in: editor)
        #expect(editor.text.contains("\nx![a]"))
        press("⌫", in: editor)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(!tv.page.isOpen(tv.page.map.rows[1]))
    }

    /// A page that starts with a table shows it drawn, with the caret there; the first key typed opens it.
    @Test func aPageThatStartsWithATableShowsIt() {
        let editor = page("| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter"), page = editor.textView.page
        editor.drawObjects = { _ in [:] }
        #expect(page.isDrawn(page.map.rows[0]) && !page.isOpen(page.map.rows[0]))
        press("⌦x", in: editor)
        #expect(page.hasCells(page.map.rows[0]))
        #expect(editor.text.hasPrefix("| x‸ | B |".replacing("‸", with: "")))
    }

    /// The caret stands right after what's typed, with a hidden line break after it too, and on its own line in a
    /// heading, an item or a quote with no words yet, and before a row's first word.
    @Test(arguments: [
        ("A\n\n‸\n", "##"), ("A\n\n‸\n", "- [ ] x"), ("A\n\n‸\n", "> "), ("A\n\n‸\n\nB\n", "## "),
        ("A\n\n‸\n\nB\n", "- "), ("A\n\n‸\n\nB\n", "**b**"), ("```\na‸\nb\n```\n", "x⌫"),
        // moved there from the row above, of which the line has this one's marks
        ("A‸\n\n# B", "→"), ("A‸\n- b", "→"), ("A‸\n\n**b** c", "→"), ("A‸\n\nB", "→"),
        ("A‸\r\nb\r\n\r\nC", "x"), ("A‸\r\n\r\n# B", "→")
    ])
    func theCaretStandsAfterWhatsTyped(start: String, keys: String) throws {
        let editor = page(start), tv = editor.textView
        let lm = try #require(tv.layoutManager), container = try #require(tv.textContainer)
        var count = 0, caret = NSRect.zero
        for key in keys {   // it's drawn after each
            press(String(key), in: editor)
            let at = tv.selectedRange()
            caret = try #require(
                lm.rectArray(
                    forCharacterRange: at, withinSelectedCharacterRange: at, in: container, rectCount: &count)?.pointee)
        }
        press("|", in: editor)   // its left side is where the caret was
        let glyph = lm.glyphIndexForCharacter(at: (tv.string as NSString).range(of: "|").location)
        let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        #expect(abs(caret.minX - line.minX - lm.location(forGlyphAt: glyph).x) < 0.1)
        #expect(line.minY <= caret.minY && caret.maxY <= line.maxY)
    }

    /// A page ends with its last words: the line break its file ends with has no line there.
    @Test(arguments: ["moveToEndOfDocument:", "moveToEndOfDocumentAndModifySelection:", "scrollToEndOfDocument:"])
    func thePageGoesToItsEnd(key: String) {
        let text = (0..<100).map { "Words \($0)" }.joined(separator: "\n\n") + "\n"
        let editor = page(text), tv = editor.textView
        tv.setSelectedRange((text as NSString).range(of: "Words 50"))
        tv.scrollRangeToVisible(tv.selectedRange())
        tv.doCommand(by: NSSelectorFromString(key))
        let last = tv.caretRect(at: tv.length - 1)
        #expect(tv.visibleRect.contains(NSPoint(x: last.midX, y: last.midY)))
    }

    /// What's typed stands where the same page has it when it's opened: no line jumps under the caret.
    @Test(arguments: [
        ("One\n\n‸", "xy"), ("One‸", "\nx\ny"), ("One\n\n‸\n\nTwo", "x"), ("- a\n\n‸", "x"),
        ("- a‸\n\n# T\n\nb", "\nx\n\ny"),
        ("a\n\n> b\n>\n> c‸\n\nd", "\nx\n\ny"), ("a\n\n```\nb‸\n```\n\nc", "\nx"), ("a\nb‸\n\nc", "\nx⌫⌫")
    ])
    func linesStandWhereTheyShould(start: String, keys: String) {
        func places(_ editor: CodeEditor) -> [CGFloat] {
            editor.textView.page.map.rows.filter { $0.text.length > 0 }
                .map { editor.textView.lineRect(at: $0.text.location).minY }
        }
        let editor = page(start)
        for key in keys {
            press(String(key), in: editor)
            #expect(places(editor) == places(page(editor.text)), "after \(key) in \(editor.text.debugDescription)")
        }
    }

    /// Turned to Markdown, the text starts beside the line numbers, not under them.
    @Test func theTurnedTextStartsBesideItsNumbers() throws {
        for (text, caret) in [("One\n\nTwo", 0), ("One\n\nTwo", 6), (String(repeating: "Words\n\n", count: 200), 900)] {
            let editor = page(text), scroll = editor.scroll
            editor.textView.setSelectedRange(NSRange(location: caret, length: 0))
            editor.face = .code
            let ruler = try #require(scroll.verticalRulerView)
            #expect(editor.textView.convert(NSPoint.zero, to: scroll).x >= ruler.convert(ruler.bounds, to: scroll).maxX)
            editor.face = .page
            #expect(editor.textView.convert(NSPoint.zero, to: scroll).x == 0)
        }
    }

    /// A selection stays as the page turns, and a search that finds an address shows the card it's on.
    @Test func whatIsSelectedStays() {
        let editor = page("A [word](https://a.b/c) more")
        select("more", in: editor)
        editor.face = .code
        editor.face = .page
        #expect(editor.selectedRange == (editor.text as NSString).range(of: "more"))
        #expect(editor.textView.linkCard?.isHidden != false)
        select("a.b", in: editor)
        #expect(editor.textView.linkCard?.isHidden == false)
    }
}
