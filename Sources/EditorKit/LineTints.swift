import AppKit

/// Whole lines filled behind the text: the cursor's, and those of a merge conflict's sides.
extension EditorTextView {
    func drawLineTints(in rect: NSRect) {
        guard !lineTints.isEmpty, let lm = layoutManager, let tc = textContainer else { return }
        let text = string as NSString
        for tint in lineTints where tint.range.length > 0 && NSMaxRange(tint.range) <= text.length {
            // The tint leaves out its last line break, because at the end of the file it would fill the empty line
            // after it too.
            var range = tint.range
            if text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
            let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var band = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            band.origin.x = 0
            band.origin.y += textContainerOrigin.y
            band.size.width = bounds.width
            guard band.intersects(rect) else { continue }
            tint.color.setFill()
            band.intersection(rect).fill()
        }
    }

    func drawLineHighlight(in rect: NSRect) {
        guard cursors.count == 1, selectedRange().length == 0, lineHighlight.alphaComponent > 0 else { return }
        var line = caretRect(at: selectedRange().location)
        line.origin.x = 0
        line.size.width = bounds.width
        lineHighlight.setFill()
        line.intersection(rect).fill()
    }
}
