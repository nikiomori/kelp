import AppKit
import Markdown

/// Keys on a page: what they change is worked out by `PageWriter`, and only the characters that differ are written.
extension EditorTextView {
    var writer: PageWriter { PageWriter(string, page.map) }

    /// Makes an edit. False without one: then the key does what it does in any text.
    @discardableResult
    func make(_ edit: PageWriter.Edit?) -> Bool {
        guard let edit = edit?.ended(lineBreak), isEditable else { return false }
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
        openAtCaret()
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
        if slash.handle(selector) { return }
        // Esc is the app's page's, which it may close.
        if page.isField, selector == #selector(cancelOperation(_:)) {
            _ = nextResponder?.tryToPerform(selector, with: nil)
            return
        }
        let caret = selectedRange()
        guard isEditable else { return move(selector) }
        if Self.changes.contains(selector) { openAtCaret() }
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertLineBreak(_:)),
            #selector(insertNewlineIgnoringFieldEditor(_:)):
            let isBreak =
                selector != #selector(insertNewline(_:))
                || NSApp.currentEvent.map { $0.type == .keyDown && $0.modifierFlags.contains(.shift) } == true
            if caret.length > 0, writer.cell(at: caret.location) == nil { deleteSelection() }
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
            let cell = writer.cell(at: caret.location)
            if caret.length == 0, let extend = Self.deletions[selector] { move(extend) }
            if caret.length == 0, let cell {   // the cell beside it stays
                let part = NSIntersectionRange(selectedRange(), cell.words)
                setSelectedRange(part.length > 0 ? part : caret)
                return deleteSelection()
            }
            // Nothing before it on its line: at a paragraph's start this is ⌫.
            guard selectedRange().length > 0 else { return commandOnPage(#selector(deleteBackward(_:))) }
            deleteSelection()
        default: move(selector)
        }
    }

    private static let changes: Set<Selector> = [
        #selector(insertNewline(_:)), #selector(insertLineBreak(_:)), #selector(insertTab(_:)),
        #selector(insertBacktab(_:)), #selector(deleteBackward(_:)), #selector(deleteForward(_:))
    ]

    /// What's drawn whole is opened to be changed: with the caret put there by the page (a file that starts with a
    /// table), by the first key.
    func openAtCaret() {
        let row = page.map.rows[page.map.row(at: selectedRange().location)]
        if page.isDrawn(row) { open(row) }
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

    /// A command that moves the caret, which goes past hidden marks in one step. A word's step that passed only marks
    /// (a link's address) goes on to the next word.
    private func move(_ selector: Selector) {
        guard !step(selector), !stepLine(selector), !stepToEdge(selector) else { return }
        let start = selectedRange(), words = page.map.rows[page.map.row(at: start.location)].text
        page.settles = true
        page.toEnd = Self.lineEdges[selector]?.isEnd
        // ⇧⌥↑ takes what's before the caret in its row first.
        if selector == #selector(moveParagraphBackwardAndModifySelection(_:)), start.length == 0,
            start.location > words.location
        {
            page.toEnd = false
        }
        defer {
            page.settles = false
            page.from = nil
            page.toEnd = nil
        }
        repeat {
            page.from = selectedRange()
            super.doCommand(by: selector)
        } while Self.wordMoves.contains(selector) && selectedRange() != page.from && !passedWords(from: start)
    }

    private static let wordMoves: Set<Selector> = [
        #selector(moveWordLeft(_:)), #selector(moveWordRight(_:)), #selector(moveWordBackward(_:)),
        #selector(moveWordForward(_:)), #selector(moveWordLeftAndModifySelection(_:)),
        #selector(moveWordRightAndModifySelection(_:)), #selector(moveWordBackwardAndModifySelection(_:)),
        #selector(moveWordForwardAndModifySelection(_:))
    ]

    /// Whether a character that shows lies between where the caret was and where it is.
    private func passedWords(from old: NSRange) -> Bool {
        let new = selectedRange()
        let ends = [(old.location, new.location), (NSMaxRange(old), NSMaxRange(new))]
        return ends.contains { ends in
            (min(ends.0, ends.1)..<max(ends.0, ends.1)).contains {
                !page.map.isHidden($0) && page.grid?.isEnd($0) != true
            }
        }
    }

    /// ← and →, a character at a time as the page reads. The text view would start over from the line's end, as it
    /// knows no place for a caret at a hidden mark.
    /// Limit: in a line that mixes writing directions the caret moves as the word it's in does.
    private func step(_ selector: Selector) -> Bool {
        guard let step = Self.steps[selector] else { return false }
        let range = selectedRange(), text = string as NSString
        let isForward = step.isForward != (step.isDrawn && isRightToLeft(at: range.location))
        var to = isForward ? NSMaxRange(range) : range.location
        var anchor = to
        if step.extends {
            anchor = isForward ? range.location : NSMaxRange(range)
            if let held = page.anchor, held == range.location || held == NSMaxRange(range) { anchor = held }
            to = anchor == range.location ? NSMaxRange(range) : range.location
        }
        if step.extends || range.length == 0 {
            guard isForward ? to < text.length : to > 0 else { return true }
            let next = text.rangeOfComposedCharacterSequence(at: isForward ? to : to - 1)
            to = writer.settled(isForward ? NSMaxRange(next) : next.location, from: to)
        }
        if !step.extends { anchor = to }
        page.settles = true
        page.isPlaced = true
        page.from = range
        setSelectedRange(NSRange(location: min(anchor, to), length: abs(anchor - to)))
        page.settles = false
        page.isPlaced = false
        page.from = nil
        page.anchor = step.extends ? anchor : nil
        scrollRangeToVisible(NSRange(location: to, length: 0))
        return true
    }

    /// The commands that take one step. `isDrawn`: left and right, which turn around in right-to-left text.
    private static let steps: [Selector: (isForward: Bool, extends: Bool, isDrawn: Bool)] = [
        #selector(moveLeft(_:)): (false, false, true), #selector(moveRight(_:)): (true, false, true),
        #selector(moveBackward(_:)): (false, false, false), #selector(moveForward(_:)): (true, false, false),
        #selector(moveLeftAndModifySelection(_:)): (false, true, true),
        #selector(moveRightAndModifySelection(_:)): (true, true, true),
        #selector(moveBackwardAndModifySelection(_:)): (false, true, false),
        #selector(moveForwardAndModifySelection(_:)): (true, true, false)
    ]

    private func isRightToLeft(at location: Int) -> Bool {
        guard let layoutManager, layoutManager.numberOfGlyphs > 0 else { return false }
        let glyph = min(layoutManager.glyphIndexForCharacter(at: location), layoutManager.numberOfGlyphs - 1)
        var level: UInt8 = 0
        layoutManager.getGlyphs(
            in: NSRange(location: glyph, length: 1), glyphs: nil, properties: nil, characterIndexes: nil,
            bidiLevels: &level)
        return level % 2 == 1
    }

    // MARK: The caret

    /// Where a selection a click or a key made stands on the page: out of the hidden marks.
    func settled(_ ranges: [NSValue]) -> [NSValue] {
        guard page.settles, !page.isPlaced, ranges.count == 1, var range = ranges.first?.rangeValue else {
            return ranges
        }
        let writer = writer, from = page.from
        func settled(_ location: Int, from: Int?) -> Int {
            guard page.toEnd != nil, let from else { return writer.settled(location, from: from) }
            let words = page.map.rows[page.map.row(at: from)].text
            return writer.settled(min(max(location, words.location), NSMaxRange(words)))
        }
        if range.length == 0 {
            let from = from.map { page.toEnd == true ? NSMaxRange($0) : $0.location }
            range.location = settled(range.location, from: from)
        } else if let from {   // with ⇧ one end moves, and the other stays
            let isEnd = range.location == from.location
            let end = isEnd ? settled(NSMaxRange(range), from: NSMaxRange(from)) : NSMaxRange(range)
            let start = isEnd ? range.location : settled(range.location, from: from.location)
            range = NSRange(location: min(start, end), length: abs(end - start))
        } else {
            let start = writer.settled(range.location), end = writer.settled(NSMaxRange(range))
            range = NSRange(location: min(start, end), length: abs(end - start))
        }
        return [NSValue(range: range)]
    }

    /// Puts a caret or a selection that ends among hidden marks where it can stand.
    func settleCaret() {
        page.settles = true
        let places = settled([NSValue(range: selectedRange())])
        page.settles = false
        setSelectedRanges(places, affinity: .downstream, stillSelecting: false)
    }

    /// The caret moved: styles chosen for the next word are forgotten, a drawn row opens for a caret moved into it, and
    /// one it left is drawn again.
    func pageSelectionChanged(_ stillSelecting: Bool) {
        page.typing = nil
        page.anchor = nil
        guard !stillSelecting else { return }
        slash.refresh()
        let caret = selectedRange(), row = page.map.rows[page.map.row(at: caret.location)]
        let isInside = NSMaxRange(caret) <= NSMaxRange(row.text) && caret.location >= row.text.location
        guard case .object = row.kind, isInside else {
            if page.opened != nil { open(nil) }
            return showLinkCard()
        }
        // Not for a caret put there by the page itself, as at the start of a file.
        if !page.isOpened(row), page.settles || caret.length > 0 { open(row) }
        showLinkCard()
    }

    /// Opens a drawn row to be changed, a table in its cells and anything else as its Markdown; with nil, draws again
    /// the one that was open.
    func open(_ row: PageMap.Row?) {
        // Several were open, once blocks were pasted into one.
        let was = page.map.rows.filter(page.isOpened), from = page.from?.location
        page.open(row, in: string)
        defer { if page.map.table != nil { enterTable(from: from) } }
        guard page.draws, let storage = textStorage else { return }
        for row in was + [row].compactMap({ $0 }) {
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
        let images = pictures(on: pasteboard)
        guard images.isEmpty else {
            addPictures(images)
            return true
        }
        let files = files(on: pasteboard)
        guard files.isEmpty else {
            editor?.takeFiles?(files)
            return true
        }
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
