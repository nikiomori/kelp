import AppKit

/// The code editor's text view: NSTextView on TextKit 1 (horizontal scrolling, the find bar, input methods, VoiceOver
/// and spelling come with it), with the current line marked and more than one cursor.
public final class EditorTextView: NSTextView {
    var lineHighlight = NSColor.clear
    var marksCursor = true   // the cursor's line tinted, and ticked beside the scroller (`CodeEditor.marksCursor`)
    /// Whole lines filled behind the text, the window's width (a merge conflict's sides). `CodeEditor.tint` sets them.
    var lineTints: [(range: NSRange, color: NSColor)] = [] { didSet { needsDisplay = true } }
    /// What Tab inserts and indenting adds: the file's own (a tab, or its spaces), else four spaces.
    var indentUnit = "    "
    /// Python and YAML: a line ending in `:` opens a block, so the next line goes in a level.
    var colonOpensBlock = false
    /// What Return and the line commands put between lines: the file's own (\r\n in a Windows file).
    var lineBreak = "\n"
    /// The cursors NSTextView can't hold. It keeps one empty selection at most, so the other carets' places are here.
    private(set) var extraCarets: [Int] = []
    private var settingCursors = false
    /// Where each cursor's selection started while ⇧ extends them all (MultiCursor), so each knows which end moves.
    var anchors: [Int] = []
    /// What's folded away (Folding).
    nonisolated let folds = Folds()
    /// Markdown shown as a page (Page/): a link's card, a block's ⋮⋮, the "/" list, where something dragged lands.
    nonisolated let page = PageLayout()
    var linkCard: LinkCard?, handle: PageHandle?, strips: [PageStrip] = []
    private(set) lazy var slash = PageSlash(self)
    var landing: PageLanding? { didSet { needsDisplay = true } }
    /// Room for a suggestion's further lines (SuggestionGhost).
    nonisolated let ghostRoom = GhostRoom()
    /// The folded block whose ⋯ is under the pointer. It brightens (`foldPlate` fades in over it), and the pointer is
    /// an arrow there, because it's a button.
    var hoveredFold: NSRange? { didSet { if hoveredFold != oldValue { showFoldHover() } } }
    let foldPlate = FoldPlate()
    /// ⌘ over a word: a link to its definition (DefinitionLink).
    let link = DefinitionLink()
    /// Told of every edit before it's made, while the old text is there (CodeEditor updates the parse tree and the line
    /// count).
    var willReplace: (([NSRange], [String]) -> Void)?
    /// Asks the app for completion items.
    var onComplete: (() -> Void)?
    var indentGuides = false { didSet { needsDisplay = true } }
    /// The columns between two guides, which is the file's indent.
    var guideColumns = 4
    /// The columns where thin lines stand across the text.
    var rulerColumns: [Int] = [] { didSet { needsDisplay = true } }
    var whitespaceMarks = WhitespaceMarks.selection { didSet { needsDisplay = true } }
    /// Takes keys for the completion list or a snippet before the text does.
    var onCommand: ((Selector) -> Bool)?
    /// Called with a key that went in as text, and (`onPointer`) with the pointer moving, or nil when it left the text.
    var onTyped: ((String) -> Void)?
    var onPointer: ((NSEvent?) -> Void)?
    /// Called for the menu's Find items.
    var onFind: ((NSFindPanelAction) -> Void)?
    /// What the find bar found, top to bottom, and the match it's on.
    var findMarks: [NSRange] = [] { didSet { needsDisplay = true } }
    var findCurrent: NSRange? { didSet { needsDisplay = true } }
    /// The marks `CodeEditor.problems` comes to in the text, top to bottom.
    var problemMarks: [ProblemMark] = []

    public var length: Int { (string as NSString).length }

    // MARK: Cursors

    /// Every cursor and selection, top to bottom.
    public var cursors: [NSRange] {
        (selectedRanges.map(\.rangeValue) + extraCarets.map { NSRange(location: $0, length: 0) }).sorted {
            $0.location < $1.location
        }
    }

    /// Sets all the cursors, kept inside the text; overlapping ones merge.
    public func setCursors(_ ranges: [NSRange]) {
        let end = length
        let all = Self.merged(
            ranges.map { range in
                let start = min(max(0, range.location), end)
                return NSRange(location: start, length: min(max(0, range.length), end - start))
            })
        let wide = all.filter { $0.length > 0 }
        anchors = []   // the next ⇧ move sets them again
        settingCursors = true
        if all.count <= 1 || wide.isEmpty {
            setSelectedRange(all.first ?? NSRange(location: min(selectedRange().location, length), length: 0))
            extraCarets = all.dropFirst().map(\.location)
        } else {
            selectedRanges = wide.map { NSValue(range: $0) }
            extraCarets = all.filter { $0.length == 0 }.map(\.location)
        }
        settingCursors = false
        needsDisplay = true
    }

    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        if !settingCursors {
            extraCarets = []
            anchors = []
        }   // a click or an arrow leaves one cursor again
        super.setSelectedRanges(
            page.isOn ? settled(ranges) : ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true   // the current line's mark and the carets move
        if page.isOn { pageSelectionChanged(stillSelecting) }
        // A cursor or a found match inside a fold opens the fold.
        for range in ranges.map(\.rangeValue) {
            for edge in [range.location, NSMaxRange(range)] {
                if let fold = folds.fold(at: edge), edge != fold.location { setFolded(fold, false) }
            }
        }
    }

    static func merged(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { ($0.location, $0.length) < ($1.location, $1.length) }.reduce(into: []) { out, range in
            guard let previous = out.last,
                range.location < NSMaxRange(previous) || range == previous
                    || (previous.length == 0 && range.location == previous.location)
            else { return out.append(range) }
            out[out.count - 1] = NSUnionRange(previous, range)
        }
    }

    // MARK: Editing

    /// Replaces each range (top to bottom, not overlapping) with its text as one undoable change. The cursors land
    /// after each new text, at `caret` within it, or (`keep`) stay where they were, moved along by the change.
    public func replace(_ ranges: [NSRange], with texts: [String], caret: [Int]? = nil, keep: Bool = false) {
        guard isEditable, !ranges.isEmpty,
            shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: texts)
        else { return }
        let before = cursors
        textStorage?.beginEditing()
        for (range, text) in zip(ranges, texts).reversed() {
            textStorage?.replaceCharacters(
                in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        }
        textStorage?.endEditing()
        didChangeText()
        let edits = zip(ranges, texts).map { ($0, ($1 as NSString).length) }
        if keep {
            return setCursors(
                before.map { cursor in
                    let start = Self.map(cursor.location, through: edits),
                        end = Self.map(NSMaxRange(cursor), through: edits)
                    return NSRange(location: start, length: max(0, end - start))
                })
        }
        var shift = 0
        setCursors(
            edits.enumerated().map { index, edit in
                defer { shift += edit.1 - edit.0.length }
                return NSRange(location: edit.0.location + shift + (caret?[index] ?? edit.1), length: 0)
            })
        scrollRangeToVisible(selectedRange())   // a Return on the last line shown brings the new line into view
    }

    /// Where `offset` is after the edits (old range and new length, top to bottom). An offset inside a replaced range
    /// goes to its start.
    static func map(_ offset: Int, through edits: [(NSRange, Int)]) -> Int {
        var shift = 0
        for (range, newLength) in edits {
            if offset <= range.location { break }
            if offset < NSMaxRange(range) { return range.location + shift }
            shift += newLength - range.length
        }
        return offset + shift
    }

    public override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: ranges, replacementStrings: strings) else { return false }
        if let strings {
            willReplace?(ranges.map(\.rangeValue), strings)
            // An edit into a fold opens it, and the other folds move along. They are laid out again once the edit is
            // in.
            let edits = zip(ranges.map(\.rangeValue), strings.map { ($0 as NSString).length }).sorted {
                $0.0.location < $1.0.location
            }
            let opened = folds.isEmpty ? [] : folds.edit(edits)
            if !opened.isEmpty { DispatchQueue.main.async { [weak self] in opened.forEach { self?.relayOut($0) } } }
        }
        return true
    }

    public override func shouldChangeText(in range: NSRange, replacementString string: String?) -> Bool {
        shouldChangeText(inRanges: [NSValue(range: range)], replacementStrings: string.map { [$0] })
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        if page.isOn {
            if replacementRange.location != NSNotFound || !typeOnPage(text) {
                super.insertText(string, replacementRange: replacementRange)
            }
            if text == "/" { slash.typed() }
            return
        }
        guard cursors.count > 1, replacementRange.location == NSNotFound, !hasMarkedText() else {
            defer { onTyped?(text) }
            if replacementRange.location == NSNotFound, !hasMarkedText(), Typing.pairs(self, text) { return }
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        let cs = cursors
        replace(cs, with: Array(repeating: text, count: cs.count))
    }

    /// The pasteboard a paste with several cursors reads from. Tests give their own, so they leave the user's
    /// clipboard alone.
    var pasteboard = NSPasteboard.general

    /// With several cursors, pastes a line at each when the clipboard has as many lines as there are cursors, and else
    /// all of it at each.
    public override func paste(_ sender: Any?) {
        if page.isOn, pasteOnPage() { return }
        let cs = cursors
        guard cs.count > 1, let text = pasteboard.string(forType: .string) else { return super.paste(sender) }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        replace(cs, with: lines.count == cs.count ? lines : Array(repeating: text, count: cs.count))
    }

    public override func doCommand(by selector: Selector) {
        if page.isOn { return commandOnPage(selector) }
        if onCommand?(selector) == true { return }
        switch selector {
        case #selector(insertNewline(_:)): Typing.newline(self)
        case #selector(insertTab(_:)): Typing.tab(self, back: false)
        case #selector(insertBacktab(_:)): Typing.tab(self, back: true)
        case #selector(deleteBackward(_:)) where cursors.count > 1: deleteAround { MultiCursor.before($0, in: $1) }
        case #selector(deleteForward(_:)) where cursors.count > 1: deleteAround { MultiCursor.after($0, in: $1) }
        case #selector(deleteWordBackward(_:)) where cursors.count > 1:
            deleteAround { MultiCursor.wordLeft($0, in: $1) }
        case #selector(deleteWordForward(_:)) where cursors.count > 1:
            deleteAround { MultiCursor.wordRight($0, in: $1) }
        case #selector(deleteToBeginningOfLine(_:)) where cursors.count > 1:
            deleteAround { i, s in s.lineRange(for: NSRange(location: i, length: 0)).location }
        case #selector(deleteBackward(_:)) where Typing.unpair(self): break
        case _ where cursors.count > 1 && MultiCursor.move(self, selector): break
        default:
            if cursors.count > 1 { setCursors([cursors[0]]) }
            super.doCommand(by: selector)
        }
    }

    /// ⌫ ⌦ ⌥⌫ ⌘⌫ at every cursor: deletes its selection, or from the cursor to where `to` says.
    private func deleteAround(to: (Int, NSString) -> Int) {
        let text = string as NSString
        let ranges = cursors.compactMap { cursor -> NSRange? in
            if cursor.length > 0 { return cursor }
            let target = to(cursor.location, text)
            return target == cursor.location
                ? nil : NSRange(location: min(target, cursor.location), length: abs(target - cursor.location))
        }
        guard !ranges.isEmpty else { return }
        let gone = Self.merged(ranges)
        replace(gone, with: gone.map { _ in "" })
    }

    /// Returns the characters laid out in `rect`, in the view's coordinates.
    func characters(in rect: NSRect) -> NSRange {
        guard let lm = layoutManager, let tc = textContainer else { return NSRange(location: 0, length: 0) }
        let inside = rect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        return lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: inside, in: tc), actualGlyphRange: nil)
    }

    // MARK: Completion

    /// The identifier left of the cursor. NSTextView's own word would take `obj.na` whole, and no label starts with
    /// that.
    public override var rangeForUserCompletion: NSRange {
        let caret = selectedRange().location
        let start = CodeEditor.word(at: caret, in: string as NSString).location
        return NSRange(location: min(start, caret), length: caret - min(start, caret))
    }

    /// Esc (NSTextView's key for it) and ⌥Esc ask the app, and the list opens when its items come.
    public override func complete(_ sender: Any?) { if !page.isOn { onComplete?() } }

    // MARK: Context menu

    /// The app's part of the context menu (Send to Agent, Copy Path and Line…), after Cut, Copy and Paste.
    var contextMenu: ((NSMenu) -> Void)?

    /// A code editor's menu, not a rich-text one: no fonts, writing direction or substitutions, and none of what the
    /// system adds to text views (Writing Tools, Siri, Services).
    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        for (title, action) in [
            (String(localized: "Cut"), #selector(cut(_:))), (String(localized: "Copy"), #selector(copy(_:))),
            (String(localized: "Paste"), #selector(paste(_:)))
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "")   // the Edit menu shows the keys
        }
        if page.isOn { addBlockItems(to: menu, at: convert(event.locationInWindow, from: nil)) }
        if let contextMenu {
            menu.addItem(.separator())
            contextMenu(menu)
        }
        return menu
    }

    // MARK: Mouse

    public override func mouseMoved(with event: NSEvent) {
        if page.isOn { return pointOnPage(event) ? () : super.mouseMoved(with: event) }
        onPointer?(event)
        let at = convert(event.locationInWindow, from: nil)
        hoveredFold = folds.isEmpty ? nil : folds.hidden.first { capsule(for: $0).contains(at) }
        if hoveredFold != nil { NSCursor.arrow.set() } else { super.mouseMoved(with: event) }
        link.update(self, at: hoveredFold == nil ? at : nil, event.modifierFlags)
    }
    public override func mouseExited(with event: NSEvent) {
        hoveredFold = nil
        if page.isOn { _ = pointOnPage(nil) }
        link.update(self, at: nil, [])
        onPointer?(nil)
        super.mouseExited(with: event)
    }

    /// ⌥-click (VS Code) or ⌃⇧-click (Xcode) adds a cursor; ⌥-drag still selects columns, in NSTextView's own way.
    public override func mouseDown(with event: NSEvent) {
        if page.isOn {
            if !clickOnPage(event) { selectOnPage { super.mouseDown(with: event) } }
            return
        }
        let at = convert(event.locationInWindow, from: nil)
        // A click on a fold's ⋯ opens the fold.
        if let fold = folds.hidden.first(where: { capsule(for: $0).contains(at) }) { return setFolded(fold, false) }
        if DefinitionLink.beside(event.modifierFlags) != nil {   // ⌘-click: the definition, or else a plain click
            if !link.open(self, at: at, event) { super.mouseDown(with: DefinitionLink.plain(event)) }
            return
        }
        let mods = event.modifierFlags.intersection([.command, .option, .shift, .control])
        guard event.clickCount == 1, isEditable, mods == .option || mods == [.control, .shift] else {
            return super.mouseDown(with: event)
        }
        let before = cursors
        if mods == .option {
            super.mouseDown(with: event)   // tracks until the button is up
            guard selectedRanges.count == 1, selectedRange().length == 0 else { return }   // a drag keeps the columns
        }
        setCursors(
            before + [
                NSRange(location: characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)), length: 0)
            ])
    }

    // MARK: Drawing

    public override func performFindPanelAction(_ sender: Any?) {
        onFind?(NSFindPanelAction(rawValue: UInt((sender as? NSMenuItem)?.tag ?? 1)) ?? .showFindPanel)
    }

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if page.isOn {
            drawPage(in: rect)
            return drawFindMarks(in: rect)
        }
        drawLineTints(in: rect)
        if marksCursor { drawLineHighlight(in: rect) }
        drawRulers(in: rect)
        drawIndentGuides(in: rect)
        drawFindMarks(in: rect)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if page.isOn { return drawMarks(in: dirtyRect) }
        drawCapsules(in: dirtyRect)
        drawProblems(in: dirtyRect)
        drawWhitespace(in: dirtyRect)
        guard !extraCarets.isEmpty, layoutManager != nil, textContainer != nil else { return }
        // Only the carets in what's drawn are drawn, because ⇧⌘L on a common word in a big file makes thousands.
        let shown = characters(in: dirtyRect.insetBy(dx: 0, dy: -20))
        insertionPointColor.setFill()
        for caret in extraCarets where caret >= shown.location && caret <= NSMaxRange(shown) {
            caretRect(at: caret).intersection(dirtyRect).fill()
        }
    }

    /// Where a caret at `location` stands in the view: one point wide and a line high.
    func caretRect(at location: Int) -> NSRect {
        guard let lm = layoutManager, let tc = textContainer else { return .zero }
        var rect: NSRect
        if location < length {
            let glyph = lm.glyphIndexForCharacter(at: location)
            rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            rect.origin.x += lm.location(forGlyphAt: glyph).x
        } else if length == 0 || !lm.extraLineFragmentRect.isEmpty {   // after a final newline
            rect = lm.extraLineFragmentRect
        } else {   // after the last character of a last line without a final newline
            let glyph = lm.glyphIndexForCharacter(at: length - 1)
            rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            rect.origin.x = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc).maxX
        }
        rect = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        rect.size.width = 1
        return rect
    }
}
