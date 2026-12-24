import AppKit
import Markdown

/// How a page's rows look: the reading page's sizes and colours (`MarkdownHTML.readingCSS`), so a document reads the
/// same where it's written and where it's only read.
struct PageLook: Equatable {
    static let column: CGFloat = 720   // the widest the text runs
    static let size: CGFloat = 16, line: CGFloat = 28
    static let codeSize: CGFloat = 13.6, codeLine: CGFloat = 20
    static let indent: CGFloat = 32   // one list in
    static let quote: CGFloat = 20   // one quote in: its bar and the room after it
    static let quoteBar: CGFloat = 4
    static let codePadding: CGFloat = 16
    static let gap: CGFloat = 14   // between two paragraphs
    static let ruleHeight: CGFloat = 1

    var background = NSColor.textBackgroundColor, text = NSColor.textColor
    var muted = NSColor.secondaryLabelColor, border = NSColor.separatorColor, subtle = NSColor.clear
    var code = NSColor.clear, dot = NSColor.clear, link = NSColor.linkColor   // linkColor follows the appearance itself

    init() {}
    init(background: NSColor, text: NSColor) {
        let dark = (background.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) < 0.5
        self.background = background
        self.text = text
        muted = NSColor(hex: dark ? 0xA1A1A6 : 0x6E6E73)
        border = NSColor(hex: dark ? 0x3D3D40 : 0xD8D8DC)
        subtle = NSColor(hex: dark ? 0x2A2A2D : 0xF5F5F7)
        let ink = dark ? NSColor.white : .black
        code = ink.withAlphaComponent(dark ? 0.09 : 0.055)
        dot = ink.withAlphaComponent(dark ? 0.11 : 0.13)
    }

    /// A space of the text.
    let space = (" " as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: PageLook.size)]).width

    // MARK: Rows

    static func font(_ kind: PageMap.Kind) -> NSFont {
        switch kind {
        case .heading(let level):
            .systemFont(ofSize: size * ([1: 1.5, 2: 1.2, 3: 1.05, 4: 1, 5: 0.875][level] ?? 0.85), weight: .bold)
        case .code, .object, .source: .monospacedSystemFont(ofSize: codeSize, weight: .regular)
        case .text, .rule: .systemFont(ofSize: size)
        }
    }

    /// The words of a table: its numbers stand one under another.
    static func cell(isHead: Bool) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: isHead ? .semibold : .regular)
    }

    /// How high the caret is among words of a font.
    static func caret(_ font: NSFont) -> CGFloat { (font.ascender - font.descender).rounded(.up) }

    /// How far a row's words are from the column's left side.
    static func indent(_ row: PageMap.Row) -> CGFloat {
        CGFloat(row.depth) * indent + CGFloat(row.quote) * quote + (row.isBoxed ? codePadding : 0)
    }

    /// The room between a row and the one above it, as the reading page's margins collapse.
    static func space(_ above: PageMap.Row?, _ row: PageMap.Row) -> CGFloat {
        guard let above, !row.continues else { return 0 }
        switch (above.kind, row.kind) {
        case (.code(_, last: false), .code(first: false, _)), (.source, .source): return 0
        case (_, .heading): return line
        case (.rule, _), (_, .rule): return 24
        case (.heading(1), _): return gap
        case (.heading, _): return gap / 2
        case (.text, .text) where above.depth > 0 && row.depth > 0:
            return row.isApart ? 8 : 4
        default: return gap
        }
    }

    /// The room inside the ground of code, over its first line and under its last.
    static func padding(_ row: PageMap.Row, isOpen: Bool) -> (over: CGFloat, under: CGFloat) {
        guard case .code(let first, let last) = row.kind else { return isOpen ? (codePadding, codePadding) : (0, 0) }
        return (first ? codePadding : 0, last ? codePadding : 0)
    }

    /// The look of a row's characters. `isOpen`: a drawn row whose Markdown shows.
    func attributes(_ row: PageMap.Row, isOpen: Bool = false) -> [NSAttributedString.Key: Any] {
        let font = Self.font(row.kind), style = NSMutableParagraphStyle()
        let isMono = row.isBoxed || isOpen || row.kind == .source
        let height = row.kind == .rule ? Self.ruleHeight : isMono ? Self.codeLine : Self.line
        let indent = Self.indent(row) + (isOpen ? Self.codePadding : 0)
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.firstLineHeadIndent = indent
        style.headIndent = indent
        if row.isBoxed || isOpen { style.tailIndent = -Self.codePadding }
        let lift = max(0, ((height - (font.ascender - font.descender)) / 2).rounded())
        let isQuiet = row.quote > 0 || row.kind == .source || row.kind == .heading(6)
        var look: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: isQuiet ? muted : text, .paragraphStyle: style, .pageLift: lift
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
