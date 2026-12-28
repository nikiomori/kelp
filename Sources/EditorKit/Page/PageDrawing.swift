import AppKit
import DesignKit
import Markdown

/// What a page draws besides its words: the dots in its margins, the marks of lists, quotes, code and rules, and what's
/// drawn whole.
extension EditorTextView {
    private static let box: CGFloat = 12, bullet: CGFloat = 5, dotStep: CGFloat = 28

    /// Under the words.
    func drawPage(in rect: NSRect) {
        if !page.isField { drawDots(in: rect) }
        drawPlaceholder()
        let rows = shownRows(in: rect)
        drawGrid()
        drawCode(rows)
        drawQuotes(rows)
    }

    /// Over the selection's colour, as the words are.
    func drawMarks(in rect: NSRect) {
        for row in shownRows(in: rect) {
            drawMarker(row)
            if row.kind == .rule { drawRule(row) }
        }
        drawPictures(in: rect)
        drawCellRing()
        drawLanding()
    }

    private func drawPictures(in rect: NSRect) {
        guard let editor else { return }
        for shown in page.pictures.shown where shown.at < length {
            let row = page.map.rows[page.map.row(at: shown.at)]
            guard page.isDrawn(row), let picture = shown.picture else { continue }
            let frame = editor.pictureFrame(row, picture)
            guard frame.intersects(rect) else { continue }
            picture.image.draw(
                in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
    }

    private func shownRows(in rect: NSRect) -> [PageMap.Row] {
        Array(page.map.rows[page.rows(in: characters(in: rect.insetBy(dx: 0, dy: -page.look.sizes.line)))])
    }

    /// The line the character at `location` is on, without the room over and under its paragraph.
    func lineRect(at location: Int) -> NSRect {
        guard let lm = layoutManager else { return .zero }
        let origin = textContainerOrigin
        if location >= length, let line = page.lastLine {
            let whole = lm.extraLineFragmentRect
            return NSRect(
                x: origin.x + line.indent, y: origin.y + whole.maxY - line.height, width: 0, height: line.height)
        }
        guard length > 0 else { return .zero }
        if let table = page.map.table, let cell = table.place(at: location).flatMap({ table[$0] }),
            let caret = (lm as? EditorLayoutManager)?.cellCaret(
                at: min(max(location, cell.words.location), NSMaxRange(cell.words)))
        {
            return NSRect(
                x: origin.x + caret.minX, y: origin.y + caret.midY - page.look.sizes.line / 2, width: caret.width,
                height: page.look.sizes.line)
        }
        let row = page.map.rows[page.map.row(at: location)]
        let shown = location == row.text.location ? page.start(of: row) : location
        let glyph = lm.glyphIndexForCharacter(at: min(shown, length - 1))
        var glyphs = NSRange()
        let whole = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs)
        let words = lm.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let room = page.room(around: lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        return NSRect(
            x: origin.x + words.minX, y: origin.y + whole.minY + room.over, width: words.width,
            height: whole.height - room.over - room.under)
    }

    /// A row's words from top to bottom.
    func extent(_ row: PageMap.Row) -> (top: CGFloat, bottom: CGFloat) {
        if page.hasCells(row), let frame = gridFrame { return (frame.minY, frame.maxY) }
        let first = lineRect(at: row.text.location)
        guard row.text.length > 0, !page.isDrawn(row) else { return (first.minY, first.maxY) }
        return (first.minY, max(first.maxY, lineRect(at: NSMaxRange(row.text) - 1).maxY))
    }

    /// The left side of a row's words.
    private func left(_ row: PageMap.Row) -> CGFloat { textContainerOrigin.x + page.look.indent(row) }
    private var right: CGFloat { textContainerOrigin.x + page.column }

    // MARK: Lists

    func boxFrame(_ row: PageMap.Row) -> NSRect {
        let line = lineRect(at: row.text.location)
        return NSRect(
            x: left(row) - page.look.sizes.box, y: (line.midY - Self.box / 2).rounded(), width: Self.box,
            height: Self.box)
    }

    private func drawMarker(_ row: PageMap.Row) {
        guard let marker = row.marker else { return }
        let line = lineRect(at: row.text.location), color = row.quote > 0 ? page.look.muted : page.look.text
        switch marker {
        case .box(let isDone, _):
            let ink = page.look.text.withAlphaComponent(step(row) == .proposed ? Metrics.unavailable : 1)
            drawBox(boxFrame(row), isDone, isPointed: page.pointedBox == row.text.location, ink: ink)
        case .bullet:
            let frame = NSRect(
                x: left(row) - page.look.sizes.bullet, y: line.midY - Self.bullet / 2 + 0.5, width: Self.bullet,
                height: Self.bullet)
            color.set()
            switch row.depth {
            case ...1: NSBezierPath(ovalIn: frame).fill()
            case 2: NSBezierPath(ovalIn: frame.insetBy(dx: 0.5, dy: 0.5)).stroke()
            default: frame.fill()
            }
        case .number(let number):
            let font = NSFont.monospacedDigitSystemFont(ofSize: page.look.sizes.text, weight: .regular)
            let words = NSAttributedString(string: "\(number).", attributes: [.font: font, .foregroundColor: color])
            let size = words.size()
            words.draw(at: NSPoint(x: left(row) - page.look.space - 2 - size.width, y: line.midY - size.height / 2))
        }
    }

    private func drawBox(_ frame: NSRect, _ isDone: Bool, isPointed: Bool, ink: NSColor) {
        let path = NSBezierPath(
            roundedRect: isDone ? frame : frame.insetBy(dx: 0.65, dy: 0.65), xRadius: 3.5, yRadius: 3.5)
        guard isDone else {
            ink.withAlphaComponent(ink.alphaComponent * (isPointed ? Self.pointedBorder : Self.border)).setStroke()
            path.lineWidth = 1.3
            return path.stroke()
        }
        (isPointed ? NSColor.accentHover : .themeAccent).setFill()
        path.fill()
        let tick = NSBezierPath()   // the view is flipped: down is up
        tick.move(to: NSPoint(x: frame.minX + 3, y: frame.minY + 6.3))
        tick.line(to: NSPoint(x: frame.minX + 5.2, y: frame.minY + 8.5))
        tick.line(to: NSPoint(x: frame.minX + 9.1, y: frame.minY + 3.8))
        tick.lineWidth = 1.5
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        NSColor.white.setStroke()
        tick.stroke()
    }
    private static let border: CGFloat = 2 / 5, pointedBorder: CGFloat = 4 / 5

    // MARK: Blocks

    private func drawRule(_ row: PageMap.Row) {
        let isChosen = window?.firstResponder === self && NSLocationInRange(selectedRange().location, row.range)
        (isChosen ? NSColor.themeAccent : page.look.border).setFill()
        let line = lineRect(at: row.text.location)
        NSRect(x: left(row), y: line.minY, width: right - left(row), height: isChosen ? 2 : 1).fill()
    }

    /// The bars beside quotes, one through the rows of a quote.
    private func drawQuotes(_ rows: [PageMap.Row]) {
        page.look.border.setFill()
        let text = string as NSString
        for (index, row) in rows.enumerated() where row.quote > 0 {
            var (top, bottom) = extent(row)
            if row.isBoxed {
                if case .code(first: true, _) = row.kind { top -= PageLook.codePadding }
                if case .code(_, last: true) = row.kind { bottom += PageLook.codePadding }
            }
            let above = index > 0 ? rows[index - 1] : nil
            for level in 0..<row.quote {
                var from = top
                if let above, above.quote > level, row.isOneQuote(with: above, in: text) {
                    from = extent(above).bottom
                }
                let x =
                    textContainerOrigin.x + CGFloat(row.depth) * page.look.sizes.indent + CGFloat(level)
                    * PageLook.quote
                NSRect(x: x, y: from, width: PageLook.quoteBar, height: bottom - from).fill()
            }
        }
    }

    private func drawCode(_ rows: [PageMap.Row]) {
        page.look.subtle.setFill()
        var ground: NSRect?
        func finish() {
            if let ground {
                NSBezierPath(roundedRect: ground, xRadius: Metrics.radiusMD, yRadius: Metrics.radiusMD).fill()
            }
            ground = nil
        }
        for row in rows {
            var isFirst = true, isLast = true
            if case .code(let first, let last) = row.kind { (isFirst, isLast) = (first, last) }
            guard row.isBoxed || page.isOpen(row) else { continue }
            let (top, bottom) = extent(row), x = left(row) - (row.isBoxed ? PageLook.codePadding : 0)
            // A block that starts over what's drawn, or ends under it, has its round corners there.
            let from = isFirst ? top - PageLook.codePadding : ground?.minY ?? top - 2 * PageLook.codePadding
            let to = bottom + (isLast ? 1 : 2) * PageLook.codePadding
            ground = NSRect(x: x, y: from, width: right - x, height: to - from)
            if isLast { finish() }
        }
        finish()
        page.look.code.setFill()
        for row in rows where row.kind.isWords || page.hasCells(row) { drawCodeWords(row) }
    }

    /// The ground of code in a line, on each line it's on.
    private func drawCodeWords(_ row: PageMap.Row) {
        guard let lm = layoutManager, let tc = textContainer else { return }
        let origin = textContainerOrigin
        for span in page.map.spans(in: row.text) where span.style == .code {
            let glyphs = lm.glyphRange(forCharacterRange: span.range, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc
            ) { line, _ in
                let height = self.page.look.sizes.codeGround
                let ground = NSRect(
                    x: line.minX + origin.x, y: line.midY - height / 2 + origin.y, width: line.width, height: height)
                NSBezierPath(roundedRect: ground, xRadius: Metrics.radiusSM, yRadius: Metrics.radiusSM).fill()
            }
        }
    }

    // MARK: Margins

    /// A dot to each line of text in the margins, fading out before the words.
    private func drawDots(in rect: NSRect) {
        let step = Self.dotStep, middle = (bounds.width / 2).rounded(), clear = PageLook.column / 2
        guard bounds.width / 2 > clear, let context = NSGraphicsContext.current?.cgContext else { return }
        let fade: CGFloat = 72
        for side in [-1.0, 1.0] {
            var away = (clear / step).rounded(.up) * step
            while away < bounds.width / 2 + 1 {
                let x = middle + side * away
                defer { away += step }
                guard x + 1 >= rect.minX, x - 1 <= rect.maxX else { continue }
                let strength = min(1, (away - clear) / fade)
                page.look.dot.withAlphaComponent(page.look.dot.alphaComponent * strength).setFill()
                var y = max(0, ((rect.minY - step / 2) / step).rounded(.down)) * step + step / 2
                while y <= rect.maxY + 1 {
                    context.addEllipse(in: NSRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    y += step
                }
                context.fillPath()
            }
        }
    }
}
