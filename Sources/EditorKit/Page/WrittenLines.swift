import AppKit
import DesignKit
import Markdown

/// Markdown as it's written, in the page's look (`CodeEditor.Face.written`): headings large, bold words bold, code on
/// its ground, and the marks between them grey. Every character shows, and the file's own lines stay lines.
extension EditorTextView {
    func styleWritten(_ part: NSRange, in storage: NSTextStorage) {
        let text = string as NSString
        storage.beginEditing()
        for index in page.rows(in: part) {
            let row = page.map.rows[index]
            guard row.range.length > 0 else { continue }
            let open = row.kind == .object(.table) ? page.map.opening(row, in: string)?.map : nil
            text.enumerateSubstrings(in: row.range, options: [.byLines, .substringNotRequired]) { _, line, whole, _ in
                storage.setAttributes(self.look(of: line, in: row, text), range: whole)
            }
            styleMarks(row, open ?? page.map, in: storage)
            text.enumerateSubstrings(in: row.range, options: [.byLines, .substringNotRequired]) { _, line, whole, _ in
                self.fit(line, whole, of: row, in: storage)
            }
        }
        storage.endEditing()
        sizeToFit()
        typingAttributes = page.look.attributes(PageMap("").rows[0])
        needsDisplay = true
    }

    /// A line's look before its styles. A row also has the blank lines over it, its code's fences, and the line under
    /// a heading that underlines it.
    private func look(of line: NSRange, in row: PageMap.Row, _ text: NSString) -> [NSAttributedString.Key: Any] {
        let hasWords = line.location <= NSMaxRange(row.text) && row.text.location <= NSMaxRange(line)
        switch row.kind {
        case .code where hasWords || !text.isBlank(line): return page.look.written(.code(first: false, last: false))
        case .heading where hasWords, .object(.table): return page.look.written(row.kind)
        default: return page.look.written(.text)
        }
    }

    /// The marks grey and in the text's own weight, and the words between them in their styles.
    private func styleMarks(_ row: PageMap.Row, _ map: PageMap, in storage: NSTextStorage) {
        let look = page.look
        if row.kind == .rule || row.kind == .source {
            return storage.addAttribute(.foregroundColor, value: look.mark, range: row.range)
        }
        let isMono = row.isBoxed || row.kind == .object(.table)
        let first = map.hidden.partitionPoint { NSMaxRange($0) <= row.range.location }
        for hidden in map.hidden[first...].prefix(while: { $0.location < NSMaxRange(row.range) }) {
            let marks = NSIntersectionRange(hidden, row.range)
            storage.addAttribute(.foregroundColor, value: look.mark, range: marks)
            guard case .heading = row.kind else { continue }
            storage.enumerateAttribute(.font, in: marks) { font, range, _ in
                guard let font = font as? NSFont else { return }
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: font.pointSize), range: range)
            }
        }
        for span in map.spans(in: row.range) {
            let words = NSIntersectionRange(span.inner, row.range)
            if span.style == .code { styleCode(span, isMono: isMono, in: storage) }
            guard words.length > 0 else { continue }
            storage.enumerateAttribute(.font, in: words) { font, range, _ in
                guard let font = font as? NSFont, span.style != .code else { return }
                let styled = isMono ? PageLook.mono(font, span.style) : PageLook.font(font, span.style)
                storage.addAttribute(.font, value: styled, range: range)
            }
            switch span.style {
            case .link: storage.addAttribute(.foregroundColor, value: look.link, range: words)
            case .strike:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: words)
            case .bold, .italic, .code: break
            }
        }
    }

    /// Code in a line stands on a ground with its backticks, which has a little room at both ends: in a table there's
    /// none, as it would move the bars.
    private func styleCode(_ span: PageMap.Span, isMono: Bool, in storage: NSTextStorage) {
        storage.addAttribute(.codeGround, value: isMono ? 0 : PageLook.codeEdge, range: span.range)
        guard !isMono, let font = storage.attribute(.font, at: span.range.location, effectiveRange: nil) as? NSFont
        else { return }
        storage.addAttribute(.font, value: PageLook.font(font, .code), range: span.range)
        storage.removeAttribute(.kern, range: span.range)
        storage.addAttribute(
            .kern, value: PageLook.codeEdge, range: NSRange(location: NSMaxRange(span.range) - 1, length: 1))
        let before = span.range.location - 1
        guard before >= 0, (string as NSString).character(at: before) != 10 else { return }
        storage.addAttribute(.kern, value: PageLook.codeEdge, range: NSRange(location: before, length: 1))
    }

    /// Where a line goes on when it wraps, and how wide it is when it doesn't (`WrappingContainer`).
    private func fit(_ line: NSRange, _ whole: NSRange, of row: PageMap.Row, in storage: NSTextStorage) {
        guard line.length > 0 else { return }
        let hang = row.kind == .text ? hang(line, row, in: storage) : 0
        var style = storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle
        let edge = storage.attribute(.codeGround, at: line.location, effectiveRange: nil) as? CGFloat ?? 0
        if hang > 0 || edge > 0, let own = style?.mutableCopy() as? NSMutableParagraphStyle {
            own.firstLineHeadIndent += edge   // no character before it has the room
            own.headIndent = min(hang, PageLook.column / 2)
            storage.addAttribute(.paragraphStyle, value: own, range: whole)
            style = own
        }
        // Past this it's wider than any line that stays whole.
        let words = line.length > 1000 ? .infinity : storage.attributedSubstring(from: line).size().width
        let width = words.rounded(.up) + 1 + (style?.firstLineHeadIndent ?? 0) - (style?.tailIndent ?? 0)
        storage.addAttribute(.writtenWidth, value: width, range: whole)
    }

    /// How far a line's words are from its start. The spaces a line starts with, and a list's mark with the spaces
    /// after it, are as wide as their characters are many (`PageLook.columnWidth`), so an item's further lines stand
    /// under its words.
    private func hang(_ line: NSRange, _ row: PageMap.Row, in storage: NSTextStorage) -> CGFloat {
        let text = string as NSString, font = page.look.font(.text), column = PageLook.columnWidth
        func isSpace(_ at: Int) -> Bool { [9, 32].contains(text.character(at: at)) }
        var end = line.location
        if NSLocationInRange(row.text.location, line) {
            end = row.text.location
        } else {
            while end < NSMaxRange(line), isSpace(end) || row.quote > 0 && text.character(at: end) == 62 { end += 1 }
        }
        var at = line.location, width: CGFloat = 0
        while at < end {
            let start = at
            if text.character(at: at) == 91 { at = min(at + 3, end) }   // a box, which can have a space inside
            while at < end, !isSpace(at) { at += 1 }
            let word = NSRange(location: start, length: at - start)
            while at < end, isSpace(at) { at += 1 }
            let part = text.substring(with: NSRange(location: start, length: at - start))
            var wide = (part as NSString).size(withAttributes: [.font: font]).width
            if part.contains("\t") {
                wide = ((width / column + CGFloat(part.count)) / 4).rounded(.up) * 4 * column - width
            } else if word.length == 0 || !["[", ">"].contains(part.prefix(1)) {
                let spaces = at - NSMaxRange(word), more = CGFloat(part.utf16.count) * column - wide
                if spaces > 0, more > 0 {
                    storage.addAttribute(
                        .kern, value: more / CGFloat(spaces), range: NSRange(location: at - spaces, length: spaces))
                    wide += more
                }
            }
            width += wide
        }
        if end > line.location, end < NSMaxRange(line),
            let edge = storage.attribute(.codeGround, at: end, effectiveRange: nil) as? CGFloat
        {
            let last = NSRange(location: end - 1, length: 1)
            let kern = storage.attribute(.kern, at: last.location, effectiveRange: nil) as? CGFloat ?? 0
            storage.addAttribute(.kern, value: kern + edge, range: last)
        }
        return width
    }

    // MARK: Drawing

    /// The grounds of code, under the words.
    func drawWritten(in rect: NSRect) {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, length > 0 else { return }
        let shown = NSIntersectionRange(
            characters(in: rect.insetBy(dx: 0, dy: -page.look.sizes.line)), NSRange(location: 0, length: length))
        page.look.subtle.setFill()
        var row = page.map.row(at: shown.location)
        while row < page.map.rows.count, page.map.rows[row].range.location <= NSMaxRange(shown) {
            guard page.map.rows[row].isBoxed else {
                row += 1
                continue
            }
            let block = page.block(at: row)
            row = block.upperBound + 1
            guard folds.fold(at: page.map.rows[block.lowerBound].text.location) == nil else { continue }
            NSBezierPath(
                roundedRect: ground(of: block, lm, storage), xRadius: Metrics.radiusMD, yRadius: Metrics.radiusMD
            ).fill()
        }
        page.look.code.setFill()
        let origin = textContainerOrigin, height = page.look.sizes.codeGround
        storage.enumerateAttribute(.codeGround, in: shown) { edge, range, _ in
            guard let edge = edge as? CGFloat, folds.fold(at: range.location) == nil else { return }
            lm.enumerateEnclosingRects(
                forGlyphRange: lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil),
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc
            ) { line, _ in   // the room at its end is its last character's own
                let ground = NSRect(
                    x: line.minX + origin.x - edge, y: line.midY - height / 2 + origin.y, width: line.width + edge,
                    height: height)
                NSBezierPath(roundedRect: ground, xRadius: Metrics.radiusSM, yRadius: Metrics.radiusSM).fill()
            }
        }
    }

    /// The ground of a block of code: as wide as the column, or as the longest of its lines that runs past it.
    private func ground(of block: ClosedRange<Int>, _ lm: NSLayoutManager, _ storage: NSTextStorage) -> NSRect {
        let text = string as NSString, rows = page.map.rows, room = textContainer?.size.width ?? 0
        var from = rows[block.lowerBound].range.location, to = NSMaxRange(rows[block.upperBound].range)
        let words = rows[block.upperBound].text
        while from < rows[block.lowerBound].text.location, [10, 13].contains(text.character(at: from)) { from += 1 }
        while to > max(from + 1, NSMaxRange(words)), text.isBlank(NSRange(location: to - 1, length: 1)) { to -= 1 }
        var widest = min(PageLook.column, room)
        storage.enumerateAttribute(.writtenWidth, in: NSRange(location: from, length: to - from)) { width, _, _ in
            if let width = width as? CGFloat, width <= room { widest = max(widest, width) }
        }
        let first = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: from), effectiveRange: nil)
        let last = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: to - 1), effectiveRange: nil)
        return NSRect(x: 0, y: first.minY, width: widest, height: last.maxY - first.minY)
            .insetBy(dx: 0, dy: -Metrics.gap).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    // MARK: Room

    /// The page's left edge, and room for lines that run past its column: in a pane without it the text starts further
    /// left.
    func fitWritten() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let free = bounds.width - PageLook.widestLine - PageLook.writtenRight
        let inset = NSSize(width: min(pageMargin, max(Self.pageSide, free)), height: PageLook.writtenInset.under)
        if textContainerInset != inset { textContainerInset = inset }
        let width = min(PageLook.widestLine, bounds.width - inset.width - Self.pageSide)
        if width > 0, let textContainer, textContainer.size.width != width {
            textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        if minSize.height != clip.bounds.height {
            minSize = NSSize(width: 0, height: clip.bounds.height)
            sizeToFit()
        }
    }

    /// The font of its plain words: the text view's own is that of its first character, which may be a heading's.
    var textFont: NSFont { page.isWritten ? page.look.font(.text) : font ?? .systemFont(ofSize: 13) }

    /// What text drawn over the editor beside `location` looks like there, and how high its line is.
    func textLook(at location: Int) -> (attributes: [NSAttributedString.Key: Any], line: CGFloat) {
        guard page.isWritten else {
            let font = font ?? CodeEditor.font
            return (typingAttributes, (layoutManager?.defaultLineHeight(for: font) ?? 0) + CodeEditor.lineExtra)
        }
        let text = string as NSString, start = text.lineRange(for: NSRange(location: location, length: 0)).location
        var look = typingAttributes
        if location > start, let own = textStorage?.attributes(at: location - 1, effectiveRange: nil) { look = own }
        let line = (look[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight ?? page.look.sizes.line
        // These place words in their line, which whoever draws them does.
        for own in [NSAttributedString.Key.paragraphStyle, .pageLift, .writtenWidth, .codeGround, .kern] {
            look[own] = nil
        }
        return (look, line)
    }
}

extension PageLayout {
    /// The rows of the block of code `row` is in.
    func block(at row: Int) -> ClosedRange<Int> {
        var first = row, last = row
        while first > 0, case .code(first: false, _) = map.rows[first].kind { first -= 1 }
        while last + 1 < map.rows.count, case .code(_, last: false) = map.rows[last].kind { last += 1 }
        return first...last
    }
}

extension NSString {
    fileprivate func isBlank(_ range: NSRange) -> Bool {
        (range.location..<NSMaxRange(range)).allSatisfy { [9, 10, 13, 32].contains(character(at: $0)) }
    }
}

extension NSAttributedString.Key {
    /// How wide a line of written Markdown is unwrapped, with the room its paragraph has around it.
    static let writtenWidth = NSAttributedString.Key("kelpWrittenWidth")
    /// Code in a line: how far its ground goes past it.
    static let codeGround = NSAttributedString.Key("kelpCodeGround")
}

extension PageLook {
    /// The widest a line the file's author broke stays whole, though it runs past the column.
    /// Limit: nothing is drawn past it, so the ⋯ of a fold after a line this long is cut off.
    static let widestLine: CGFloat = 960
    static let writtenRight: CGFloat = 40   // the room after it
    static let writtenInset = (over: CGFloat(36), under: CGFloat(44))
    /// The room of code in a line at each end of its ground, and the width of one character of a list's marks.
    static let codeEdge: CGFloat = 4, columnWidth: CGFloat = 8

    /// The look of a line as it's written. All lines are as high as the page's, but those of a block of code.
    func written(_ kind: PageMap.Kind) -> [NSAttributedString.Key: Any] {
        let font = font(kind), style = NSMutableParagraphStyle(), isCode = if case .code = kind { true } else { false }
        let height = isCode ? sizes.codeLine : sizes.line, isMono = font.isFixedPitch
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.tabStops = []
        style.defaultTabInterval = 4 * (isMono ? font.maximumAdvancement.width : Self.columnWidth)
        if isCode {
            style.firstLineHeadIndent = Self.codePadding
            style.headIndent = Self.codePadding
            style.tailIndent = -Self.codePadding
        }
        let lift = max(0, ((height - (font.ascender - font.descender)) / 2).rounded())
        var look: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: text, .paragraphStyle: style, .pageLift: lift
        ]
        if case .heading = kind { look[.kern] = -0.01 * font.pointSize }
        return look
    }

    /// The font of words in `style` among code, all of whose characters stay as wide.
    static func mono(_ font: NSFont, _ style: PageMap.Style) -> NSFont {
        style == .bold
            ? .monospacedSystemFont(ofSize: font.pointSize, weight: .semibold)
            : style == .italic
                ? Self.font(font, .italic) : font
    }
}
