import AppKit
import DesignKit

/// A tab's title, as wide as its words in the heaviest weight a title takes (a finished agent's, unread), so the tab
/// keeps its width, and the tabs after it their places, when its title turns to it. In a squeezed strip
/// the strip gives it a width (`given`, `TabStrip.share`); a chat's title then shows the words that fit it, and is no
/// wider than they are.
final class TabTitle: WordsLabel {
    static var widest: NSFont { .ui(TextSize.row, weight: .news) }
    /// The width the strip gives the title; nil while every title fits whole.
    var given: CGFloat? {
        didSet { if given != oldValue { invalidateIntrinsicContentSize() } }
    }
    private var cachedForms: (key: String, forms: [CGFloat])?

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        let text = whole ?? stringValue
        size.width = given.map { $0 - sides } ?? max(size.width, width(of: text, in: Self.widest))
        return size
    }
    /// The field's frame is this much wider than the width it asks for (its alignment insets).
    private var sides: CGFloat { alignmentRectInsets.left + alignmentRectInsets.right }
    /// How wide the field is with its whole title (`given` is a frame width too).
    var wholeWidth: CGFloat {
        let text = whole ?? stringValue
        return max(width(of: text), width(of: text, in: Self.widest)) + sides
    }

    /// The tab's own layout comes first, while the title has its old width (none, the first time), so what lies over
    /// the words (the line under them, the working light) is placed again once the title is laid out.
    override func layout() {
        super.layout()
        onWords?()
    }

    /// What a chat's title asks for with its last word alone. Nil for a title cut with "…".
    var shortest: CGFloat? { forms?.last.map { $0 - sides } }
    /// A chat's title by words: how wide each shorter form is, in the heaviest weight, from the whole title down to its
    /// last word. Nil for a title cut with "…".
    var forms: [CGFloat]? {
        guard let whole else { return nil }
        let key = "\(Self.widest.pointSize) \(whole)"   // the text size changes the widths
        if let cachedForms, cachedForms.key == key { return cachedForms.forms }
        var forms = [CGFloat](), room = CGFloat.infinity
        while true {
            let form = TitleWords.short(whole) { width(of: $0, in: Self.widest) <= room }
            let wide = width(of: form, in: Self.widest)
            if let last = forms.last, wide >= last { break }   // nothing shorter by words
            forms.append(wide)
            room = wide - 1
        }
        cachedForms = (key, forms)
        return forms
    }
}
