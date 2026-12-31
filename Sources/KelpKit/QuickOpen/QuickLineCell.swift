import AppKit
import Core
import DesignKit

/// A taller palette row: a title, and under it a line of a text with what was typed in it (`QuickItem.line`).
@MainActor
final class QuickLineCell: PaletteCell {
    static let id = NSUserInterfaceItemIdentifier("quickOpen.line")
    let image = NSImageView()
    let title = NSTextField.label("", font: .ui(TextSize.body))
    let line = NSTextField.label("", font: .ui(TextSize.row), color: .secondaryLabelColor)
    let note = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        let words = NSStackView(views: [title, line])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 0
        for label in [title, line] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.init(1), for: .horizontal)   // so the note sits at the row's end
        }
        note.setContentHuggingPriority(.required, for: .horizontal)
        note.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [image, words, note])
        row.distribution = .fill
        row.spacing = Metrics.gapWide
        row.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.gapWide, bottom: 0, right: Metrics.gapWide)
        image.widthAnchor.constraint(equalToConstant: TextSize.of(Metrics.iconMenu)).isActive = true
        pin(row)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ item: QuickOpen.Item, _ words: String, typed: String) {
        image.image = item.image ?? .symbol(item.icon)
        title.stringValue = item.title
        note.stringValue = item.note
        let text = NSMutableAttributedString(
            string: words,
            attributes: [
                .font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: NSParagraphStyle.truncatingTail
            ])
        let found = (words as NSString).range(
            of: typed.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive)
        if found.location != NSNotFound {
            text.addAttributes(
                [.font: NSFont.ui(TextSize.row, weight: .semibold), .foregroundColor: NSColor.labelColor], range: found)
        }
        line.attributedStringValue = text
        setAccessibilityLabel([item.title, words, item.note].joined(separator: ", "))
    }
}
