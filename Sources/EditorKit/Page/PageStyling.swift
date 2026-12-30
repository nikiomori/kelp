import AppKit
import DesignKit
import Markdown

/// The page's look put on the text: fonts, colours and spacing as its rows and styles say, over what an edit changed.
extension EditorTextView {
    /// Styles the rows that read differently since they were last styled; all of them at first and in a new look.
    func stylePage() {
        // An edit moves the selection before it's done, and what's set then never reaches the layout manager:
        // `didChangeText` is still to come.
        guard page.isOn || page.isWritten, let storage = textStorage, storage.editedMask.isEmpty else { return }
        // An input method's letters keep their own look until they're done; the cells after them still move.
        guard !hasMarkedText() else {
            if page.map.table != nil { fitGrid() } else { sizeToFit() }
            return fitField()
        }
        let all = NSRange(location: 0, length: storage.length)
        var part = all
        if let styled = page.styled {
            let edited = page.edited.map { edited in
                page.rows(in: edited).map { page.map.rows[$0].range }.reduce(edited, NSUnionRange)
            }
            let changed = page.map.changed(from: styled, storage.length - page.styledLength)
            guard let both = [edited, changed].compactMap({ $0 }).reduceUnion() else { return }
            part = NSIntersectionRange(both, all)
        }
        page.styled = page.map
        page.styledLength = storage.length
        page.edited = nil
        if page.isWritten { return styleWritten(part, in: storage) }
        let isHeld = page.isHeld
        page.isHeld = true
        // Both before the rows change: the caret's line is laid out right then.
        styleLastLine()
        editor?.placePictures()
        storage.beginEditing()
        for index in page.rows(in: part) { style(index, in: storage) }
        storage.endEditing()
        page.isHeld = isHeld
        if page.map.table != nil {
            fitGrid()
        } else {
            fitContainer()
            sizeToFit()
        }
        needsDisplay = true
        fitField()
    }

    private func style(_ index: Int, in storage: NSTextStorage) {
        let map = page.map, row = map.rows[index]
        if let table = map.table, page.hasCells(row) { return style(table, row, in: storage) }
        storage.setAttributes(page.look.attributes(row, isOpen: page.isOpen(row)), range: row.range)
        if row.kind.isWords { styleSpans(in: row.text, storage) }
        if step(row) == .proposed {
            storage.addAttribute(
                .foregroundColor, value: page.look.text.withAlphaComponent(Metrics.unavailable), range: row.text)
        }
    }

    private func style(_ table: PageTable, _ row: PageMap.Row, in storage: NSTextStorage) {
        storage.setAttributes(page.look.attributes(PageMap("").rows[0]), range: row.range)
        storage.addAttribute(.font, value: page.look.cell(isHead: false), range: row.range)
        if row.quote > 0 { storage.addAttribute(.foregroundColor, value: page.look.muted, range: row.range) }
        for cell in table.rows[0] {
            storage.addAttribute(.font, value: page.look.cell(isHead: true), range: cell.inside)
        }
        styleSpans(in: table.range, storage)
    }

    private func styleSpans(in range: NSRange, _ storage: NSTextStorage) {
        for span in page.map.spans(in: range) {
            let words = NSIntersectionRange(span.inner, range)
            guard words.length > 0 else { continue }
            storage.enumerateAttribute(.font, in: words) { font, range, _ in
                guard let font = font as? NSFont else { return }
                storage.addAttribute(.font, value: PageLook.font(font, span.style), range: range)
            }
            switch span.style {
            case .link: storage.addAttribute(.foregroundColor, value: page.look.link, range: words)
            case .strike:
                storage.addAttributes(
                    [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: page.look.muted],
                    range: words)
            case .code: storage.removeAttribute(.kern, range: words)
            case .bold, .italic: break
            }
        }
    }

    /// The empty paragraph a text can end with: what the layout manager needs to know of its line, and the look of
    /// what's typed there.
    private func styleLastLine() {
        guard let row = page.map.rows.last else { return }
        let above = page.map.rows.dropLast().last, look = page.look
        let isEmpty = row.text.length == 0 && row.text.location == page.length
        page.lastLine =
            isEmpty
            ? (
                look.indent(row), look.space(above, row), row.isBoxed ? look.sizes.codeLine : look.sizes.line,
                PageLook.caret(look.font(row.kind))
            ) : nil
        if isEmpty { typingAttributes = page.look.attributes(row) }
        // With no text there's nothing to lay out again, and its one line was made before the page knew its height.
        if page.length == 0, let textContainer { layoutManager?.textContainerChangedGeometry(textContainer) }
    }

    /// The column in the middle of the pane, as wide as the reading page's, and the page as high as the pane at least.
    func fitPage() {
        guard page.isOn else { return page.isWritten ? fitWritten() : () }
        guard !page.isField else { return fitWidth(NSSize(width: PageFieldView.side, height: 0)) }
        guard let clip = enclosingScrollView?.contentView else { return }
        let isNarrow = bounds.width <= Self.narrowPage
        fitWidth(NSSize(width: pageMargin, height: isNarrow ? 30 : 76))
        if minSize.height != clip.bounds.height {
            minSize = NSSize(width: 0, height: clip.bounds.height)
            sizeToFit()
        }
    }
    /// The room beside the column.
    var pageMargin: CGFloat { max(Self.pageSide, ((bounds.width - PageLook.column) / 2).rounded()) }
    private func fitWidth(_ inset: NSSize) {
        if textContainerInset != inset {
            textContainerInset = inset
            needsDisplay = true
        }
        let width = bounds.width - 2 * inset.width
        if width > 0 { page.column = width }
        fitContainer()
    }
    /// The container is as wide as the column. Nothing is drawn past it, so for a wider table that's open it's as wide
    /// as that, and the lines around it stay in the column (`WrappingContainer`).
    func fitContainer() {
        let width = max(page.column, page.grid.map { $0.edges[$0.edges.count - 1] + PageGrid.line } ?? 0)
        guard let tc = textContainer, tc.size.width != width else { return }
        tc.size = NSSize(width: width, height: .greatestFiniteMagnitude)
    }
    private static let narrowPage: CGFloat = 760
    static let pageSide: CGFloat = 16

    /// The reading page has a little less room over the text than under it; an inset is the same at both ends.
    public override var textContainerOrigin: NSPoint {
        if page.isWritten { return NSPoint(x: textContainerInset.width, y: PageLook.writtenInset.over) }
        let origin = super.textContainerOrigin
        guard page.isOn, !page.isField else { return origin }
        return NSPoint(x: origin.x, y: textContainerInset.height - (bounds.width <= Self.narrowPage ? 2 : 4))
    }

    public override func setFrameSize(_ size: NSSize) {
        let before = frame.width
        super.setFrameSize(page.isField ? NSSize(width: size.width, height: page.fieldHeight) : size)
        guard page.isOn || page.isWritten, frame.width != before else { return }
        fitPage()
        guard page.isOn else { return }
        if page.map.table != nil { fitGrid() }
        editor?.placePictures()
        fitField()
    }

    // In the middle of an edit the layout manager makes the view as high as what's laid out by then, and scrolls to
    // where it takes the first line that showed to be. A page keeps its height and its place until it's laid out again.
    private var isHeld: Bool { (layoutManager as? EditorLayoutManager)?.isHeld == true }
    public override func setConstrainedFrameSize(_ size: NSSize) {
        if !isHeld { super.setConstrainedFrameSize(size) }
    }
    /// Asked to draw anew, a text view lays out what shows, also when it's told not to. Lines laid out in the middle of
    /// a change would stay as they are, though not all glyphs were there. It's asked for again once it's done.
    public override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout: Bool) {
        if !isHeld { super.setNeedsDisplay(rect, avoidAdditionalLayout: avoidAdditionalLayout) }
    }
    public override func scrollRangeToVisible(_ range: NSRange) {
        guard !isHeld else { return }
        // The break a file ends with has no line on a page (`lastLine`): the text view would go to the top for it.
        let isEnd = page.isOn && page.lastLine == nil && NSMaxRange(range) == length && length > 0
        super.scrollRangeToVisible(isEnd ? NSRange(location: length - 1, length: 0) : range)
    }
    public override func scroll(_ point: NSPoint) {
        if !isHeld { super.scroll(point) }
    }

    /// The rows as the text is after an edit, before the app hears of it.
    public override func didChangeText() {
        stylePage()
        if page.isOn {
            hidePointed()
            slash.refresh()
        }
        super.didChangeText()
    }

    /// All of the text is new (the file changed on disk, or it's a read-only version).
    func newPage() {
        page.read(string)
        stylePage()
        hidePointed()
        slash.close()
    }

    /// What shows under the pointer goes, until it moves: a block's handle, a table's strips.
    func hidePointed() {
        handle?.hide()
        editor?.pageUse.run?.hide()
        pointStrips(at: nil)
    }

    /// Dragging selected words would leave their marks behind.
    /// Limit: words move by cut and paste, blocks by their handle.
    public override func dragSelection(with event: NSEvent, offset: NSSize, slideBack: Bool) -> Bool {
        !page.isOn && super.dragSelection(with: event, offset: offset, slideBack: slideBack)
    }

    /// ⌘C on a page takes the Markdown, whole.
    public override func copy(_ sender: Any?) {
        if !page.isOn || !copyFromPage(to: pasteboard) { super.copy(sender) }
    }
    public override func cut(_ sender: Any?) {
        guard page.isOn else { return super.cut(sender) }
        if copyFromPage(to: pasteboard) { commandOnPage(#selector(deleteBackward(_:))) }
    }

    /// The editor this is the text of.
    var editor: CodeEditor? { delegate as? CodeEditor }
}

extension [NSRange] {
    fileprivate func reduceUnion() -> NSRange? {
        guard let first else { return nil }
        return dropFirst().reduce(first, NSUnionRange)
    }
}

extension CodeEditor {
    static let inset = NSSize(width: 4, height: 6), linePadding: CGFloat = 5   // around code

    /// Characters a page has at most: all of it is laid out again at each step of a pane being resized, which takes
    /// 45 ms for that many.
    public static let pageLimit = 120_000

    /// What the text shows as.
    public enum Face: Sendable {
        case code
        /// Markdown as a page to write on, with its marks hidden.
        case page
        /// Markdown as it's written, in the page's look, with its marks grey.
        case written
    }
    public var face: Face {
        get { textView.page.isOn ? .page : textView.page.isWritten ? .written : .code }
        set { if newValue != face { turn(to: newValue) } }
    }
    public var showsPage: Bool { face == .page }

    private func turn(to face: Face) {
        let tv = textView, page = tv.page, kept = tv.heldPlace()
        dropSuggestion()
        dropNextEdit()
        closeCompletions()
        unfoldAll()
        if face != .code {
            let all = NSRange(location: 0, length: tv.length)
            for mark in [NSAttributedString.Key.foregroundColor, .backgroundColor] {
                tv.layoutManager?.removeTemporaryAttribute(mark, forCharacterRange: all)
            }
            marked = []
        }
        if page.isOn {
            tv.linkCard?.close()
            tv.hidePointed()
            tv.slash.close()
            reveal()   // it may still be waiting for its pictures
        }
        page.isWritten = face == .written   // the reader asks
        page.isHeld = true
        if face != .code { page.read(tv.string) }
        page.isOn = face == .page
        if face == .code {
            // After it's off: a new inset can tile the scroll view, which fits a page that's on (`fitPage`).
            tv.textContainerInset = Self.inset
            tv.minSize = .zero
        }
        page.styled = nil
        styled = nil
        colored = nil
        tv.textContainer?.lineFragmentPadding = face == .code ? Self.linePadding : 0
        scroll.rulersVisible = face == .code
        (scroll as? EditorScrollView)?.marks.isHidden = face != .code
        refreshAppearance()
        refreshSticky()
        page.isHeld = false
        tv.relayOut(NSRange(location: 0, length: tv.length))
        if face == .page { tv.settleCaret() }
        tv.restore(kept)
    }

    /// The page's colours and rows (`refreshAppearance`).
    func dressPage(_ colors: Colors) {
        let page = textView.page
        let look =
            isField
            ? PageLook(background: fieldGround, text: colors.text, sizes: .field)
            : PageLook(background: colors.background, text: colors.text)
        if look != page.look {
            page.look = look
            page.styled = nil
            page.pictures.isStale = true
            page.fit()
        }
        textView.typingAttributes = look.attributes(PageMap("").rows[0])
        textView.fitPage()
        textView.stylePage()
    }
}

extension EditorTextView {
    /// What stays in its place on screen when the page turns: the caret when it's on screen, else the first line.
    func heldPlace() -> (location: Int, y: CGFloat, isTop: Bool) {
        let shown = visibleRect, caret = caretRect(at: selectedRange().location)
        let isTop = shown.minY <= 0
        if shown.intersects(caret) { return (selectedRange().location, caret.minY - shown.minY, isTop) }
        let first = characters(in: shown).location
        return (first, caretRect(at: first).minY - shown.minY, isTop)
    }

    func restore(_ place: (location: Int, y: CGFloat, isTop: Bool)) {
        // A tab that opens has no width yet: its text is laid out once it has one.
        guard !page.isField, let scroll = enclosingScrollView, scroll.contentSize.width > 0, let lm = layoutManager,
            let tc = textContainer
        else { return }
        lm.ensureLayout(for: tc)
        sizeToFit()
        scroll.tile()
        let clip = scroll.contentView, left = -clip.contentInsets.left   // beside the line numbers, not under them
        var y: CGFloat = 0
        let caret = caretRect(at: min(place.location, length))
        // At its top it stays there, with the margin over it, when that shows the caret.
        if !place.isTop || caret.maxY > clip.bounds.height {
            let most = max(0, frame.height - clip.bounds.height)
            y = min(max(0, caret.minY - place.y), most)
        }
        clip.scroll(to: NSPoint(x: left, y: y))
        scroll.reflectScrolledClipView(clip)
    }
}
