import AppKit

/// The empty line after a final newline is as tall as the lines above it. The typesetter sets that line without asking
/// the delegate, which gives every other line its height.
final class EditorLayoutManager: NSLayoutManager {
    /// The page the text shows as, when it does.
    var page: PageLayout?

    override func setExtraLineFragmentRect(
        _ fragmentRect: NSRect, usedRect: NSRect, textContainer container: NSTextContainer
    ) {
        var fragmentRect = fragmentRect, usedRect = usedRect
        if let page, page.isOn {
            // A page ends with its last words. The line after them shows when it's a paragraph of its own.
            guard let line = page.lastLine else {
                return super.setExtraLineFragmentRect(.zero, usedRect: .zero, textContainer: container)
            }
            let top = fragmentRect.minY > 0 ? line.before : 0
            fragmentRect.size.height = top + line.height
            usedRect = NSRect(
                x: line.indent, y: fragmentRect.minY + top + ((line.height - line.caret) / 2).rounded(), width: 0,
                height: line.caret)
            return super.setExtraLineFragmentRect(fragmentRect, usedRect: usedRect, textContainer: container)
        }
        if let page, page.isWritten, !fragmentRect.isEmpty {
            let line = page.look.sizes.line, caret = PageLook.caret(page.look.font(.text))
            fragmentRect.size.height = line
            usedRect.origin.y = fragmentRect.minY + ((line - caret) / 2).rounded()
            usedRect.size.height = caret
        } else if !fragmentRect.isEmpty {
            fragmentRect.size.height += CodeEditor.lineExtra
            usedRect.size.height += CodeEditor.lineExtra
        }
        super.setExtraLineFragmentRect(fragmentRect, usedRect: usedRect, textContainer: container)
    }

    // MARK: A page

    /// The rows an edit touched are laid out whole, from a line that shows: a line break that's hidden, or shown as a
    /// space, gets a line of its own when the layout starts at it.
    override func processEditing(
        for storage: NSTextStorage, edited actions: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int,
        invalidatedRange: NSRange
    ) {
        let rows = page.flatMap { $0.isOn ? $0.whole(invalidatedRange) : nil } ?? invalidatedRange
        super.processEditing(for: storage, edited: actions, range: range, changeInLength: delta, invalidatedRange: rows)
    }

    private var isPage: Bool { page?.isOn == true || page?.isWritten == true }
    /// Whether a page is in the middle of a change, when none of it can be laid out.
    var isHeld: Bool { isPage && (page?.isHeld == true || textStorage?.editedMask.isEmpty == false) }

    /// All of a page is laid out to say how high it is, from its top on: what's under an edit only moves then. Left to
    /// itself the layout manager lays out what shows first and guesses how high the rest is. With a table's Markdown
    /// hidden in one line each guess moved the page and asked for the next, and a click never returned.
    override func usedRect(for container: NSTextContainer) -> NSRect {
        if isPage, !isHeld, let view = container.textView, view.frame.width > 0 {
            // It makes glyphs for 8,192 characters at a time. Made with the lines, those of a table that goes on in the
            // next part would take the words after it into its line.
            ensureGlyphs(forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0))
            ensureLayout(for: container)
        }
        return super.usedRect(for: container)
    }
    /// The typesetter asks that the glyphs of each row of an open table are made again once the table is laid out anew.
    /// They'd be made with the lines then, and so would all that come after them.
    @available(macOS, deprecated: 10.11)   // as what it stands for
    override func invalidateGlyphs(onLayoutInvalidationForGlyphRange range: NSRange) {
        if !isPage { super.invalidateGlyphs(onLayoutInvalidationForGlyphRange: range) }
    }

    // MARK: A table's cells (Page/PageGrid)

    /// Where the caret asked about last stands: the caller reads it after the call.
    private let caretRect = UnsafeMutablePointer<NSRect>.allocate(capacity: 1)
    deinit { caretRect.deallocate() }

    override func rectArray(
        forCharacterRange range: NSRange, withinSelectedCharacterRange selected: NSRange, in container: NSTextContainer,
        rectCount: UnsafeMutablePointer<Int>
    ) -> UnsafeMutablePointer<NSRect>? {
        guard range.length == 0, let caret = cellCaret(at: range.location) ?? rowEndCaret(at: range.location)
        else {
            return super.rectArray(
                forCharacterRange: range, withinSelectedCharacterRange: selected, in: container, rectCount: rectCount)
        }
        caretRect.initialize(to: caret)
        rectCount.pointee = 1
        return caretRect
    }
    override func fillBackgroundRectArray(
        _ rects: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor
    ) {
        let given = Array(UnsafeBufferPointer(start: rects, count: count)), own = grounds(given, of: range)
        super.fillBackgroundRectArray(own, count: own.count, forCharacterRange: range, color: color)
    }
    override func glyphRange(forBoundingRect rect: NSRect, in container: NSTextContainer) -> NSRange {
        withRows(super.glyphRange(forBoundingRect: rect, in: container), in: rect)
    }
    override func glyphRange(
        forBoundingRectWithoutAdditionalLayout rect: NSRect, in container: NSTextContainer
    ) -> NSRange {
        withRows(super.glyphRange(forBoundingRectWithoutAdditionalLayout: rect, in: container), in: rect)
    }
    override func glyphIndex(
        for point: NSPoint, in container: NSTextContainer,
        fractionOfDistanceThroughGlyph part: UnsafeMutablePointer<CGFloat>?
    ) -> Int {
        guard let found = cellGlyph(at: point) else {
            return super.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: part)
        }
        part?.pointee = found.part
        return found.glyph
    }
    override func glyphIndex(for point: NSPoint, in container: NSTextContainer) -> Int {
        cellGlyph(at: point)?.glyph ?? super.glyphIndex(for: point, in: container)
    }
    override func characterIndex(
        for point: NSPoint, in container: NSTextContainer,
        fractionOfDistanceBetweenInsertionPoints part: UnsafeMutablePointer<CGFloat>?
    ) -> Int {
        guard let found = cellGlyph(at: point) else {
            return super.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: part)
        }
        part?.pointee = found.part
        return characterIndexForGlyph(at: found.glyph)
    }
}
