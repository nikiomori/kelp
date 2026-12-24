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
