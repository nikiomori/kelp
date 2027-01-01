import AppKit
import DesignKit
import Markdown

/// The sizes a page is set in.
struct PageSizes: Equatable {
    var text: CGFloat, line: CGFloat
    var code: CGFloat, codeLine: CGFloat, codeGround: CGFloat   // the last: how high the ground of code in a line is
    /// The six levels of headings, and the room over one and under it.
    var headings: [CGFloat], weight: NSFont.Weight, over: CGFloat, under: CGFloat
    var gap: CGFloat, rule: CGFloat   // between two paragraphs, and around a rule
    /// One list in, and how far before an item's words its box and its bullet start.
    var indent: CGFloat, box: CGFloat, bullet: CGFloat
    var cell: CGFloat   // over and under a table's words

    /// A file's page: as the reading page is (`MarkdownHTML.readingCSS`), so a document reads the same where it's
    /// written and where it's only read.
    static let reading = PageSizes(
        text: 16, line: 28, code: 13.6, codeLine: 20, codeGround: 22, headings: [24, 19.2, 16.8, 16, 14, 13.6],
        weight: .bold, over: 28, under: 7, gap: 14, rule: 24, indent: 32, box: 22, bullet: 17, cell: 9)
    /// A field on a page of the app's: its text is the app's (`TextSize`).
    @MainActor static var field: PageSizes {
        let scale = TextSize.scale, text = TextSize.body * scale, heading = TextSize.heading * scale
        return PageSizes(
            text: text, line: (20 * scale).rounded(), code: 11 * scale, codeLine: (16 * scale).rounded(),
            codeGround: (18 * scale).rounded(), headings: [17 * scale, heading, heading, text, text, text],
            weight: .semibold, over: 10, under: 10, gap: 10, rule: 12, indent: 20, box: 20, bullet: 13, cell: 7)
    }
}

/// How a page's rows look: their sizes and colours.
struct PageLook: Equatable {
    static let column: CGFloat = 720   // the widest the text runs
    static let quote: CGFloat = 20   // one quote in: its bar and the room after it
    static let quoteBar: CGFloat = 4
    static let codePadding: CGFloat = 16
    static let ruleHeight: CGFloat = 1

    let sizes: PageSizes
    var background = NSColor.textBackgroundColor, text = NSColor.textColor
    var muted = NSColor.secondaryLabelColor, border = NSColor.separatorColor, subtle = NSColor.clear
    /// Marks that show, as in a text shown as it's written.
    var mark = NSColor.secondaryLabelColor
    var code = NSColor.clear, dot = NSColor.clear, link = NSColor.linkColor   // linkColor follows the appearance itself

    init(sizes: PageSizes = .reading) {
        self.sizes = sizes
        space = (" " as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: sizes.text)]).width
    }
    init(background: NSColor, text: NSColor, sizes: PageSizes = .reading) {
        self.init(sizes: sizes)
        let dark = (background.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) < 0.5
        self.background = background
        self.text = text
        muted = NSColor(hex: dark ? 0xA1A1A6 : 0x6E6E73)
        mark = NSColor(hex: dark ? 0x8E8E93 : 0x6E6E73)
        border = NSColor(hex: dark ? 0x3D3D40 : 0xD8D8DC)
        subtle = NSColor(hex: dark ? 0x2A2A2D : 0xF5F5F7)
        let ink = dark ? NSColor.white : .black
        code = ink.withAlphaComponent(dark ? 0.09 : 0.055)
        dot = ink.withAlphaComponent(dark ? 0.11 : 0.13)
    }

    /// A space of the text.
    let space: CGFloat

    // MARK: Rows

    func font(_ kind: PageMap.Kind) -> NSFont {
        switch kind {
        case .heading(let level): .systemFont(ofSize: sizes.headings[min(level, 6) - 1], weight: sizes.weight)
        case .code, .object, .source: .monospacedSystemFont(ofSize: sizes.code, weight: .regular)
        case .text, .rule: .systemFont(ofSize: sizes.text)
        }
    }

    /// The words of a table: its numbers stand one under another.
    func cell(isHead: Bool) -> NSFont {
        .monospacedDigitSystemFont(ofSize: sizes.text, weight: isHead ? .semibold : .regular)
    }

    /// How high the caret is among words of a font.
    static func caret(_ font: NSFont) -> CGFloat { (font.ascender - font.descender).rounded(.up) }

    /// How far a row's words are from the column's left side.
    func indent(_ row: PageMap.Row) -> CGFloat {
        CGFloat(row.depth) * sizes.indent + CGFloat(row.quote) * Self.quote + (row.isBoxed ? Self.codePadding : 0)
    }

    /// The room between a row and the one above it, as the reading page's margins collapse.
    func space(_ above: PageMap.Row?, _ row: PageMap.Row) -> CGFloat {
        guard let above, !row.continues else { return 0 }
        switch (above.kind, row.kind) {
        case (.code(_, last: false), .code(first: false, _)), (.source, .source): return 0
        case (_, .heading): return sizes.over
        case (.rule, _), (_, .rule): return sizes.rule
        case (.heading(1), _): return sizes.gap
        case (.heading, _): return sizes.under
        case (.text, .text) where above.depth > 0 && row.depth > 0:
            return row.isApart ? 8 : 4
        default: return sizes.gap
        }
    }

    /// The room inside the ground of code, over its first line and under its last.
    static func padding(_ row: PageMap.Row, isOpen: Bool) -> (over: CGFloat, under: CGFloat) {
        guard case .code(let first, let last) = row.kind else { return isOpen ? (codePadding, codePadding) : (0, 0) }
        return (first ? codePadding : 0, last ? codePadding : 0)
    }

    /// The look of a row's characters. `isOpen`: a drawn row whose Markdown shows.
    func attributes(_ row: PageMap.Row, isOpen: Bool = false) -> [NSAttributedString.Key: Any] {
        let font = font(row.kind), style = NSMutableParagraphStyle()
        let isMono = row.isBoxed || isOpen || row.kind == .source
        let height = row.kind == .rule ? Self.ruleHeight : isMono ? sizes.codeLine : sizes.line
        let indent = indent(row) + (isOpen ? Self.codePadding : 0)
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.firstLineHeadIndent = indent
        style.headIndent = indent
        if row.isBoxed || isOpen { style.tailIndent = -Self.codePadding }
        let lift = max(0, ((height - (font.ascender - font.descender)) / 2).rounded())
        let isQuiet = row.quote > 0 || row.kind == .source || row.kind == .heading(6)
        var look: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: isQuiet ? muted : text, .paragraphStyle: style, PageKey.pageLift: lift
        ]
        if case .heading = row.kind { look[.kern] = -0.01 * font.pointSize }
        return look
    }

    /// The font of words in `style`, on words in `font`.
    static func font(_ font: NSFont, _ style: PageMap.Style) -> NSFont {
        switch style {
        case .bold:
            let isItalic = font.fontDescriptor.symbolicTraits.contains(.italic)
            let isHeavy = font.fontDescriptor.symbolicTraits.contains(.bold)
            guard !isHeavy else { return font }
            let bold = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
            return isItalic ? Self.font(bold, .italic) : bold
        case .italic:
            let slanted = font.fontDescriptor.withSymbolicTraits(
                font.fontDescriptor.symbolicTraits.union(.italic))
            return NSFont(descriptor: slanted, size: font.pointSize) ?? font
        case .code:
            return .monospacedSystemFont(ofSize: (font.pointSize * 8.5).rounded() / 10, weight: .regular)
        case .strike, .link: return font
        }
    }
}

extension PageMap.Row {
    /// On the ground of a code block.
    var isBoxed: Bool { if case .code = kind { true } else { false } }
}
