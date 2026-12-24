import AppKit
import Markdown

/// Keys on a page: what they change is worked out by `PageWriter`, and only the characters that differ are written.
extension EditorTextView {
    var writer: PageWriter { PageWriter(string, page.map) }

    /// Makes an edit. False without one: then the key does what it does in any text.
    @discardableResult
    func make(_ edit: PageWriter.Edit?) -> Bool {
        guard let edit, isEditable else { return false }
        let old = (string as NSString).substring(with: edit.range) as NSString, new = edit.text as NSString
        let (gone, fresh) = CodeEditor.changed(old, new)
        if gone.length > 0 || fresh.length > 0 {
            let range = NSRange(location: edit.range.location + gone.location, length: gone.length)
            replace([range], with: [new.substring(with: fresh)])
        }
        if selectedRange() != edit.selection { setSelectedRange(edit.selection) }
        page.typing = edit.typing
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// Text typed on the page. False: the text view puts it in itself.
    func typeOnPage(_ words: String) -> Bool {
        guard isEditable, !hasMarkedText(), !words.isEmpty else { return false }
        guard selectedRange().length > 0 else {
            return make(writer.type(words, at: selectedRange().location, typing: page.typing))
        }
        let styles = writer.styles(at: selectedRange().location + 1)
        deleteSelection()
        if !styles.isEmpty { page.typing = styles }
        return make(writer.type(words, at: selectedRange().location, typing: page.typing))
    }

    /// Deletes what's selected, with the marks of what's gone.
    private func deleteSelection() {
        let range = selectedRange()
        guard range.length > 0, !make(writer.delete(range)) else { return }
        replace([range], with: [""])
    }

    func commandOnPage(_ selector: Selector) {
        let caret = selectedRange()
        guard isEditable else { return move(selector) }
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertLineBreak(_:)),
            #selector(insertNewlineIgnoringFieldEditor(_:)):
            let isBreak =
                selector != #selector(insertNewline(_:))
                || NSApp.currentEvent.map { $0.type == .keyDown && $0.modifierFlags.contains(.shift) } == true
            if caret.length > 0 { deleteSelection() }
            let at = selectedRange().location
            if !make(isBreak ? writer.lineBreak(at: at) : writer.newline(at: at)) { Typing.newline(self) }
        case #selector(insertTab(_:)), #selector(insertBacktab(_:)):
            let isOut = selector == #selector(insertBacktab(_:))
            if !make(writer.indent(caret, out: isOut)) { Typing.tab(self, back: isOut) }
        case #selector(deleteBackward(_:)) where caret.length == 0:
            if !make(writer.backspace(at: caret.location)) { super.doCommand(by: selector) }
        case #selector(deleteForward(_:)) where caret.length == 0:
            if !make(writer.deleteForward(at: caret.location)) { super.doCommand(by: selector) }
        case #selector(deleteBackward(_:)), #selector(deleteForward(_:)): deleteSelection()
        case _ where Self.deletions[selector] != nil:
            if caret.length == 0, let extend = Self.deletions[selector] { move(extend) }
            // Nothing before it on its line: at a paragraph's start this is ⌫.
            guard selectedRange().length > 0 else { return commandOnPage(#selector(deleteBackward(_:))) }
            deleteSelection()
        default: move(selector)
        }
    }

    /// ⌥⌫, ⌘⌫ and the like, by the selection each deletes.
    private static let deletions: [Selector: Selector] = [
        #selector(deleteWordBackward(_:)): #selector(moveWordBackwardAndModifySelection(_:)),
        #selector(deleteWordForward(_:)): #selector(moveWordForwardAndModifySelection(_:)),
        #selector(deleteToBeginningOfLine(_:)): #selector(moveToBeginningOfLineAndModifySelection(_:)),
        #selector(deleteToEndOfLine(_:)): #selector(moveToEndOfLineAndModifySelection(_:)),
        #selector(deleteToBeginningOfParagraph(_:)): #selector(moveToBeginningOfParagraphAndModifySelection(_:)),
        #selector(deleteToEndOfParagraph(_:)): #selector(moveToEndOfParagraphAndModifySelection(_:))
    ]

    /// A command that moves the caret, which goes past hidden marks in one step.
    private func move(_ selector: Selector) {
        page.settles = true
        page.from = selectedRange()
        defer {
            page.settles = false
            page.from = nil
        }
        super.doCommand(by: selector)
    }

    // MARK: The caret

    /// Where a selection a click or a key made stands on the page: out of the hidden marks.
    func settled(_ ranges: [NSValue]) -> [NSValue] {
        guard page.settles, ranges.count == 1, var range = ranges.first?.rangeValue else { return ranges }
        let writer = writer, from = page.from
        if range.length == 0 {
            range.location = writer.settled(range.location, from: from?.location)
        } else if let from {   // with ⇧ one end moves, and the other stays
            let isEnd = range.location == from.location
            let end =
                isEnd
                ? writer.settled(NSMaxRange(range), from: NSMaxRange(from)) : NSMaxRange(range)
            let start = isEnd ? range.location : writer.settled(range.location, from: from.location)
            range = NSRange(location: min(start, end), length: abs(end - start))
        } else {
            let start = writer.settled(range.location), end = writer.settled(NSMaxRange(range))
            range = NSRange(location: min(start, end), length: abs(end - start))
        }
        return [NSValue(range: range)]
    }

    /// Puts a caret that's among hidden marks where it can stand.
    func settleCaret() {
        page.settles = true
        setSelectedRange(NSRange(location: selectedRange().location, length: 0))
        page.settles = false
    }

    /// The caret moved: styles chosen for the next word are forgotten, a drawn row opens for a caret moved into it, and
    /// one it left is drawn again.
    func pageSelectionChanged(_ stillSelecting: Bool) {
        page.typing = nil
        guard !stillSelecting else { return }
        let caret = selectedRange(), row = page.map.rows[page.map.row(at: caret.location)]
        let isInside = NSMaxRange(caret) <= NSMaxRange(row.text) && caret.location >= row.text.location
        guard case .object = row.kind, isInside else {
            if page.opened != nil { open(nil) }
            return showLinkCard()
        }
        // Not for a caret put there by the page itself, as at the start of a file.
        if !page.isOpen(row), page.settles || caret.length > 0 { open(row) }
        showLinkCard()
    }

    /// Shows a drawn row's Markdown to change; with nil, draws again the one that was open.
    func open(_ row: PageMap.Row?) {
        let was = page.map.rows.first(where: page.isOpen)
        page.opened = row?.text
        page.fit()
        guard page.draws, let storage = textStorage else { return }
        for row in [was, row].compactMap({ $0 }) {
            page.edited = page.edited.map { NSUnionRange($0, row.range) } ?? row.range
        }
        guard page.edited.map({ NSMaxRange($0) <= storage.length }) == true else { return }
        stylePage()
    }

    // MARK: Copying

    /// ⌘C: the Markdown, and the same as rich text for an app that takes it (Notes, Mail).
    func copyFromPage(to board: NSPasteboard) -> Bool {
        let range = selectedRange()
        guard range.length > 0 else { return false }
        let words = writer.markdown(range)
        board.clearContents()
        board.setString(words, forType: .string)
        board.setString(MarkdownHTML.render(words), forType: .html)
        return true
    }

    func pasteOnPage() -> Bool {
        guard isEditable, let words = pasteboard.string(forType: .string) else { return false }
        let range = selectedRange()
        if range.length > 0, let address = Self.address(words), make(writer.link(range, to: address)) { return true }
        if range.length > 0 { deleteSelection() }
        let made = make(writer.paste(words, at: selectedRange().location))
        if !made { replace([selectedRange()], with: [words]) }
        return true
    }

    /// The address a text is, when that's all it is.
    static func address(_ text: String) -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.contains(where: \.isWhitespace), let url = URL(string: words), url.host()?.isEmpty == false,
            ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return words
    }
}
