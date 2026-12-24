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
        if !fragmentRect.isEmpty {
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
        guard range.length == 0, let caret = cellCaret(at: range.location) else {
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
        guard let grid, let top = gridTop, NSIntersectionRange(range, grid.table.range).length > 0,
            let origin = firstTextView?.textContainerOrigin
        else { return super.fillBackgroundRectArray(rects, count: count, forCharacterRange: range, color: color) }
        let table = grid.frame(top: top).offsetBy(dx: 0, dy: origin.y)
        var grounds = cellGrounds(range).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
        for rect in UnsafeBufferPointer(start: rects, count: count) {   // the lines over the table and under it
            let (over, under) = (min(rect.maxY, table.minY), max(rect.minY, table.maxY + PageGrid.under))
            if over > rect.minY {
                grounds.append(NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: over - rect.minY))
            }
            if under < rect.maxY {
                grounds.append(NSRect(x: rect.minX, y: under, width: rect.width, height: rect.maxY - under))
            }
        }
        super.fillBackgroundRectArray(grounds, count: grounds.count, forCharacterRange: range, color: color)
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
