import AppKit
import Markdown

/// The mouse on a page: a click ticks a box or opens what's drawn whole, and ⌘-click opens a link.
extension EditorTextView {
    /// Whether the page took the click.
    func clickOnPage(_ event: NSEvent) -> Bool {
        let at = convert(event.locationInWindow, from: nil)
        let isOpening = event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command
        if isOpening, let address = address(at: at) {
            editor?.onLink?(address)
            return true
        }
        if isEditable, let row = box(at: at), case .box(let isDone, let place) = row.marker {
            if takeStep(row) { return true }
            let kept = selectedRange()
            make(writer.tick(at: place, !isDone, caret: kept.location))
            if kept.length > 0 { setSelectedRange(kept) }
            return true
        }
        guard isEditable, event.clickCount == 1, !event.modifierFlags.contains(.shift),
            let object = editor?.object(at: at)
        else { return false }
        open(object, at: at)
        return true
    }

    /// A click or a drag in the text: the caret stays out of hidden marks.
    func selectOnPage(_ track: () -> Void) {
        page.settles = true
        track()
        page.settles = false
    }

    /// The row whose box is at a point, with a little room around the box to hit it.
    func box(at point: NSPoint) -> PageMap.Row? {
        let shown = page.rows(in: characters(in: NSRect(x: 0, y: point.y, width: bounds.width, height: 1)))
        return shown.lazy.map { self.page.map.rows[$0] }.first { row in
            guard case .box = row.marker else { return false }
            return self.boxFrame(row).insetBy(dx: -5, dy: -6).contains(point)
        }
    }

    /// The address of the link at a point, in the words or in something drawn.
    func address(at point: NSPoint) -> String? {
        if let object = editor?.object(at: point), let picture = object.picture, picture.size.width > 0 {
            let scale = picture.size.width / object.frame.width
            let inside = NSPoint(
                x: (point.x - object.frame.minX) * scale, y: (point.y - object.frame.minY) * scale)
            return picture.links.last { $0.rect.contains(inside) }?.address
        }
        guard let lm = layoutManager, let tc = textContainer, length > 0 else { return nil }
        let inside = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: inside, in: tc)
        guard lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc).contains(inside),
            case .link(let address)? = writer.link(at: lm.characterIndexForGlyph(at: glyph))?.style
        else { return nil }
        return address
    }

    /// The pointer over the page: an arrow over a box, a hand over a link while ⌘ is down. Nil when it left.
    /// False: it's the text's own.
    func pointOnPage(_ event: NSEvent?) -> Bool {
        let at = event.map { convert($0.locationInWindow, from: nil) }
        let box = at.flatMap { isEditable ? box(at: $0)?.text.location : nil }
        if box != page.pointedBox {
            page.pointedBox = box
            needsDisplay = true
        }
        guard let event, let at else {
            hidePointed()
            return false
        }
        pointStrips(at: at)
        let handle = handle ?? PageHandle(self)
        self.handle = handle
        handle.point(at: at)
        let run = pointRun(at: at)
        if box != nil || ([handle] + run + strips).contains(where: { !$0.isHidden && $0.frame.contains(at) }) {
            NSCursor.arrow.set()
        } else if event.modifierFlags.contains(.command), address(at: at) != nil {
            NSCursor.pointingHand.set()
        } else if editor?.object(at: at) != nil {
            NSCursor.arrow.set()
        } else {
            return false
        }
        return true
    }

    /// Three clicks select the paragraph, all of its lines in the text.
    public override func selectionRange(
        forProposedRange range: NSRange, granularity: NSSelectionGranularity
    ) -> NSRange {
        guard page.isOn, granularity == .selectByParagraph else {
            return super.selectionRange(forProposedRange: range, granularity: granularity)
        }
        return page.rows(in: range).map { page.map.rows[$0].text }.reduce(range, NSUnionRange)
    }
}
