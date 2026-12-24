import AppKit
import DesignKit
import Markdown

/// The page's look put on the text: fonts, colours and spacing as its rows and styles say, over what an edit changed.
extension EditorTextView {
    /// Styles the rows that read differently since they were last styled; all of them at first and in a new look.
    func stylePage() {
        guard page.isOn, !hasMarkedText(), let storage = textStorage else { return }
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
        storage.beginEditing()
        for index in page.rows(in: part) { style(index, in: storage) }
        storage.endEditing()
        styleLastLine()
        editor?.placePictures()
        // From the row above: a line break that's hidden, or shown as a space, gets a line of its own when the layout
        // starts at it.
        let above = page.map.rows[max(0, page.map.row(at: part.location) - 1)].text.location
        let from = min(above, part.location)
        relayOut(NSRange(location: from, length: NSMaxRange(part) - from))
    }

    private func style(_ index: Int, in storage: NSTextStorage) {
        let map = page.map, row = map.rows[index]
        storage.setAttributes(page.look.attributes(row, isOpen: page.isOpen(row)), range: row.range)
        guard row.kind.isWords else { return }
        for span in map.spans(in: row.text) {
            let words = NSIntersectionRange(span.inner, row.text)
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
        let above = page.map.rows.dropLast().last
        let isEmpty = row.text.length == 0 && row.text.location == page.length
        page.lastLine =
            isEmpty
            ? (
                PageLook.indent(row), PageLook.space(above, row), row.isBoxed ? PageLook.codeLine : PageLook.line,
                PageLook.caret(PageLook.font(row.kind))
            ) : nil
        if isEmpty { typingAttributes = page.look.attributes(row) }
    }

    /// The column in the middle of the pane, as wide as the reading page's, and the page as high as the pane at least.
    func fitPage() {
        guard page.isOn, let clip = enclosingScrollView?.contentView else { return }
        let isNarrow = bounds.width <= Self.narrowPage
        let side = max(Self.pageSide, ((bounds.width - PageLook.column) / 2).rounded())
        let inset = NSSize(width: side, height: isNarrow ? 30 : 76)
        if textContainerInset != inset {
            textContainerInset = inset
            needsDisplay = true
        }
        let width = bounds.width - 2 * side
        if let tc = textContainer, tc.size.width != width, width > 0 {
            tc.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        if minSize.height != clip.bounds.height {
            minSize = NSSize(width: 0, height: clip.bounds.height)
            sizeToFit()
        }
    }
    private static let narrowPage: CGFloat = 760, pageSide: CGFloat = 16

    /// The reading page has a little less room over the text than under it; an inset is the same at both ends.
    public override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        guard page.isOn else { return origin }
        return NSPoint(x: origin.x, y: textContainerInset.height - (bounds.width <= Self.narrowPage ? 2 : 4))
    }

    public override func setFrameSize(_ size: NSSize) {
        let before = frame.width
        super.setFrameSize(size)
        guard page.isOn, frame.width != before else { return }
        fitPage()
        editor?.placePictures()
    }

    /// The rows as the text is after an edit, before the app hears of it.
    public override func didChangeText() {
        if page.isOn {
            stylePage()
            handle?.hide()
            slash.refresh()
        }
        super.didChangeText()
    }

    /// All of the text is new (the file changed on disk, or it's a read-only version).
    func newPage() {
        page.read(string)
        stylePage()
        handle?.hide()
        slash.close()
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

    /// Characters a page has at most: it's read again at each key, which takes 45 ms for that many.
    public static let pageLimit = 120_000

    /// Whether the Markdown shows as a page to write on, with its marks hidden, or as it's written.
    public var showsPage: Bool {
        get { textView.page.isOn }
        set { if newValue != showsPage { turnPage(newValue) } }
    }

    private func turnPage(_ on: Bool) {
        let tv = textView, page = tv.page, kept = tv.heldPlace()
        dropSuggestion()
        dropNextEdit()
        closeCompletions()
        if on {
            unfoldAll()
            let all = NSRange(location: 0, length: tv.length)
            for mark in [NSAttributedString.Key.foregroundColor, .backgroundColor] {
                tv.layoutManager?.removeTemporaryAttribute(mark, forCharacterRange: all)
            }
            marked = []
            page.read(tv.string)
        } else {
            tv.textContainerInset = Self.inset
            tv.minSize = .zero
            tv.linkCard?.close()
            tv.handle?.hide()
            tv.slash.close()
        }
        page.isOn = on
        page.styled = nil
        styled = nil
        colored = nil
        tv.textContainer?.lineFragmentPadding = on ? 0 : Self.linePadding
        scroll.rulersVisible = !on
        (scroll as? EditorScrollView)?.marks.isHidden = on
        refreshAppearance()
        refreshSticky()
        tv.relayOut(NSRange(location: 0, length: tv.length))
        if on { tv.settleCaret() }
        tv.restore(kept)
    }

    /// The page's colours and rows (`refreshAppearance`).
    func dressPage(_ colors: Colors) {
        let look = PageLook(background: colors.background, text: colors.text), page = textView.page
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
    func heldPlace() -> (location: Int, y: CGFloat) {
        let shown = visibleRect, caret = caretRect(at: selectedRange().location)
        if shown.intersects(caret) { return (selectedRange().location, caret.minY - shown.minY) }
        let first = characters(in: shown).location
        return (first, caretRect(at: first).minY - shown.minY)
    }

    func restore(_ place: (location: Int, y: CGFloat)) {
        guard let scroll = enclosingScrollView, let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        sizeToFit()
        scroll.tile()
        let clip = scroll.contentView, left = -clip.contentInsets.left   // beside the line numbers, not under them
        var y: CGFloat = 0
        if place.y != 0 || place.location != 0 {
            let most = max(0, frame.height - clip.bounds.height)
            y = min(max(0, caretRect(at: min(place.location, length)).minY - place.y), most)
        }
        clip.scroll(to: NSPoint(x: left, y: y))
        scroll.reflectScrolledClipView(clip)
    }
}
