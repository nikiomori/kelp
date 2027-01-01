import AppKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import EditorKit

/// A Markdown page that's a field on a page of the app's: a task's notes.
@MainActor
struct PageFieldTests {
    private static var windows: [NSWindow] = []

    /// The app's page around a field: it scrolls, the field doesn't.
    private final class Around: NSView {
        override var isFlipped: Bool { true }
    }

    private func field(_ text: String, width: CGFloat = 400, height: CGFloat = 200) -> (CodeEditor, NSScrollView) {
        _ = NSApplication.shared
        let editor = CodeEditor(field: text, url: URL(fileURLWithPath: "/tmp/task.md"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered,
            defer: true)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height)), around = Around()
        window.contentView = scroll
        scroll.documentView = around
        around.addSubview(editor.view)
        Self.windows.append(window)
        size(editor, in: scroll)
        window.makeFirstResponder(editor.textView)
        return (editor, scroll)
    }
    /// Lays the field out as the app's page does: as high as it says it is.
    private func size(_ editor: CodeEditor, in scroll: NSScrollView) {
        let width = scroll.frame.width
        editor.view.setFrameSize(NSSize(width: width, height: editor.view.frame.height))
        editor.view.setFrameSize(NSSize(width: width, height: editor.view.intrinsicContentSize.height))
        scroll.documentView?.setFrameSize(NSSize(width: width, height: editor.view.frame.height))
    }

    @Test func aFieldIsAsHighAsItsWords() {
        let (editor, scroll) = field("One")
        let one = editor.view.intrinsicContentSize.height
        #expect(one == editor.textView.page.look.sizes.line)
        editor.textView.setSelectedRange(NSRange(location: 3, length: 0))
        editor.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        editor.textView.insertText("Two", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.text == "One\n\nTwo")
        let two = editor.view.intrinsicContentSize.height
        #expect(two == 2 * one + editor.textView.page.look.sizes.gap)
        editor.setText("One")
        #expect(editor.view.intrinsicContentSize.height == one)
        // Fewer words on a line in a narrower page.
        editor.setText(String(repeating: "word ", count: 40))
        let wide = editor.view.intrinsicContentSize.height
        scroll.setFrameSize(NSSize(width: 200, height: 200))
        size(editor, in: scroll)
        #expect(editor.view.intrinsicContentSize.height > 1.5 * wide)
    }

    /// Also while an input method composes its letters.
    @Test func aFieldGrowsWithComposedLetters() {
        let (editor, _) = field("One"), view = editor.textView, one = editor.view.intrinsicContentSize.height
        view.setSelectedRange(NSRange(location: 3, length: 0))
        for (letters, lines) in [(String(repeating: "漢字 ", count: 30), 3.0), ("漢", 1), ("", 1)] {
            view.setMarkedText(
                letters, selectedRange: NSRange(location: (letters as NSString).length, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(editor.view.intrinsicContentSize.height >= lines * one)
            #expect(editor.view.intrinsicContentSize.height < (lines + 2) * one)
        }
        #expect(editor.view.intrinsicContentSize.height == one)
    }

    /// Everything done in a field (`PageWork`): its lines stand as if it had been opened with that text.
    @Test func linesStandAsInAFieldOpenedAnew() async throws {
        let (editor, scroll) = field(PageWork.text)
        scroll.window?.orderFront(nil)   // never seen (unseen.c); only on screen it's laid out as it changes
        defer { scroll.window?.orderOut(nil) }
        editor.drawObjects = PageWork.draw
        var work = PageWork(editor) { width in
            scroll.setFrameSize(NSSize(width: width, height: 200))
            size(editor, in: scroll)
        }
        try await work.check(steps: 120)
    }

    @Test func anEmptyFieldSaysWhatItsForAndHasALine() {
        let (editor, _) = field("")
        editor.placeholder = "Write"
        #expect(editor.view.intrinsicContentSize.height == editor.textView.page.look.sizes.line)
        #expect(editor.textView.caretRect(at: 0).height > 0)
        // And again once all that was written is gone.
        editor.textView.insertText("Notes", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.textView.selectAll(nil)
        editor.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editor.text.isEmpty)
        #expect(editor.view.intrinsicContentSize.height == editor.textView.page.look.sizes.line)
    }

    /// Its colours are the page's around it, light or dark, whatever the editor's theme is: code on a grey that shows
    /// there, and tables and pictures drawn on the page's own ground.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func aFieldsColoursAreThePagesAround(name: NSAppearance.Name)
        throws
    {
        let (editor, scroll) = field("One `two`")
        scroll.window?.appearance = NSAppearance(named: name)
        let ground = try #require(editor.pageText.background.usingColorSpace(.sRGB))
        let code = try #require(editor.textView.page.look.code.usingColorSpace(.sRGB))
        let words = try #require(editor.pageText.color.usingColorSpace(.sRGB))
        let isDark = name == .darkAqua
        #expect((ground.brightnessComponent < 0.5) == isDark)
        #expect((code.brightnessComponent > 0.5) == isDark && (words.brightnessComponent > 0.5) == isDark)
    }

    /// The caret goes out of sight at the bottom: the app's page scrolls to it.
    @Test func theAppsPageScrollsToTheCaret() {
        let text = (1...40).map { "Line \($0)" }.joined(separator: "\n\n")
        let (editor, scroll) = field(text)
        #expect(scroll.contentView.bounds.minY == 0)
        editor.textView.doCommand(by: #selector(NSResponder.moveToEndOfDocument(_:)))
        #expect(scroll.contentView.bounds.maxY >= editor.textView.frame.height - 1)
        #expect(editor.textView.enclosingScrollView === scroll)
    }

    // MARK: Steps

    private final class Asked { var run: [Int] = [], taken: [Int] = [] }
    private func steps(_ text: String) -> (CodeEditor, Asked) {
        let (editor, _) = field(text), asked = Asked()
        editor.steps = PageSteps(
            state: { $0.contains("proposed") ? .proposed : $0.contains("[x]") ? .plain : .open }, tip: { "Do it" },
            run: { asked.run.append($0) }, take: { asked.taken.append($0) })
        return (editor, asked)
    }

    /// ▶ stands after the words of an open step, and starts that one.
    @Test(arguments: [(0, nil), (1, 3), (2, nil), (3, nil), (4, 6)] as [(Int, Int?)])
    func aStepStartsFromItsLine(row: Int, line: Int?) throws {
        let (editor, asked) = steps(
            "Notes\n\n- [ ] Copy <!-- k:1a2b -->\n- [x] Done\n- [ ] Idea <!-- proposed by:s1 -->\n  - [ ] Inside")
        let text = editor.textView, words = text.lineRect(at: text.page.map.rows[row].text.location)
        let run = try #require(text.pointRun(at: NSPoint(x: words.minX + 4, y: words.midY)).first as? NSButton)
        #expect(run.isHidden == (line == nil))
        if line != nil {
            #expect(run.frame.minX > words.maxX && run.frame.minX < words.maxX + 12)
            #expect(abs(run.frame.midY - words.midY) <= 1)
            #expect(run.toolTip == "Do it")
            click(run)
        }
        #expect(asked.run == (line.map { [$0] } ?? []))
    }

    /// A step an agent proposed is faint; its box takes it, and any other box is ticked.
    @Test func aProposedStepsBoxTakesIt() throws {
        let text = "- [ ] Copy\n- [ ] Idea <!-- proposed by:s1 -->"
        let (editor, asked) = steps(text)
        let view = editor.textView, rows = view.page.map.rows
        func ink(_ row: Int) throws -> CGFloat {
            let color = view.textStorage?.attribute(
                .foregroundColor, at: rows[row].text.location, effectiveRange: nil)
            return try #require(color as? NSColor).alphaComponent
        }
        #expect(try ink(1) < ink(0))
        #expect(view.takeStep(rows[1]))
        #expect(!view.takeStep(rows[0]))
        #expect(asked.taken == [2] && editor.text == text)
    }

    // MARK: Files

    /// Files that aren't pictures are the app's to keep; a file's own page has nowhere to keep them.
    @Test(arguments: [true, false])
    func otherFilesGoToTheApp(takes: Bool) throws {
        let (editor, _) = field("Notes"), drag = FileDrag(), board = drag.draggingPasteboard
        defer { board.releaseGlobally() }
        let file = URL(fileURLWithPath: "/tmp/call.vtt")
        board.clearContents()
        board.writeObjects([file as NSURL])
        var taken: [URL] = []
        if takes { editor.takeFiles = { taken = $0 } }
        #expect(editor.textView.files(on: board) == (takes ? [file] : []))
        if takes {
            #expect(editor.textView.draggingEntered(drag) == .copy)
            #expect(editor.textView.performDragOperation(drag))
            #expect(taken == [file] && editor.text == "Notes")
        }
    }
}
