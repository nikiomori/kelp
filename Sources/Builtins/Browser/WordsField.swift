// The field for writing to an agent about a part of a page (PageWords.swift puts it there).
import AppKit
import DesignKit
import KelpKit

/// The field: whose chat it is, what to write, and Send. With nothing typed the part of the page goes alone.
@MainActor
final class WordsField: NSView, NSTextFieldDelegate {
    private let icon = NSImageView(), field = NSTextField()
    /// The errors it is about, over it.
    private let column = NSStackView()
    private var errors: [PageError] = []
    /// Whose chat it is. A click chooses another.
    let name = PointerButton(frame: .zero)
    var onSend: () -> Void = {}, onClose: () -> Void = {}, onName: () -> Void = {}
    private(set) lazy var send = TextButton(String(localized: "Send")) { [weak self] in self?.onSend() }
    var typed: String {
        get { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        set { field.stringValue = newValue }
    }
    var isSending = false {
        didSet { (send.isEnabled, name.isEnabled, field.isEditable) = (!isSending, !isSending, !isSending) }
    }

    init() {
        super.init(frame: .zero)
        name.font = .ui(TextSize.row)
        name.contentTintColor = .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        name.image = .symbol("chevron.down", "")
        (name.imagePosition, name.imageHugsTitle) = (.imageTrailing, true)
        name.symbolConfiguration = .chrome(Metrics.iconTiny)
        name.onClick = { [weak self] in self?.onName() }
        name.toolTip = String(localized: "Choose another chat")
        field.placeholderString = String(localized: "Write about this")
        field.font = .ui(TextSize.body)
        (field.isBordered, field.drawsBackground, field.focusRingType) = (false, false, .none)
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
        send.isMain = true
        let row = NSStackView(views: [icon, name, field, send])
        row.spacing = Metrics.gap
        row.edgeInsets = NSEdgeInsets(
            top: Metrics.gap, left: Metrics.gapWide, bottom: Metrics.gap, right: Metrics.gap)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (column.orientation, column.spacing) = (.vertical, 0)
        column.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        pin(FloatingCard(column))
        name.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 1 / 3).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ chat: String, _ logo: NSImage?, about bit: PageBit) {
        name.title = chat
        icon.image = logo
        let (what, tip) =
            switch bit {
            case .words:
                (
                    String(localized: "Write about the selected words"),
                    String(localized: "Send the selected words to \(chat)")
                )
            case .picture:
                (String(localized: "Write about the picture"), String(localized: "Send the picture to \(chat)"))
            case .part: (String(localized: "Write about this part"), String(localized: "Send this part to \(chat)"))
            case .link: (String(localized: "Write about the link"), String(localized: "Send the link to \(chat)"))
            case .page: (String(localized: "Write about the page"), String(localized: "Send the page to \(chat)"))
            case .errors:
                (String(localized: "Write about these errors"), String(localized: "Send these errors to \(chat)"))
            }
        if case .errors(let all) = bit, all != errors {
            errors = all
            list(all)
            field.placeholderString = what
        }
        field.setAccessibilityLabel(what)
        send.toolTip = tip
    }
    private func list(_ errors: [PageError]) {
        for old in column.arrangedSubviews.dropLast() { old.removeFromSuperview() }
        let line = NSBox()
        line.boxType = .separator
        for (index, part) in [ErrorList(errors), line].enumerated() {
            column.insertArrangedSubview(part, at: index)
            part.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
    }
    func takeKeys() { window?.makeFirstResponder(field) }

    /// Under the words, or over them where there is no room, and never past the page's edges. The page's top is 0.
    /// `hangs`: under the middle of something in the bar.
    nonisolated static func stand(under words: NSRect, in page: NSSize, height: CGFloat, hangs: Bool = false) -> NSRect
    {
        let inset = Metrics.inset, width = min(Metrics.codeCardWidth, page.width - 2 * inset)
        let x = min(max(words.minX - (hangs ? width / 2 : 0), inset), page.width - inset - width)
        if hangs { return NSRect(x: x, y: Metrics.gapTight, width: width, height: height) }
        let under = words.maxY + Metrics.gap, over = words.minY - Metrics.gap - height
        let last = page.height - inset - height
        let y = under <= last ? under : over >= inset ? over : last
        return NSRect(x: x, y: max(y, inset), width: width, height: height)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)): onSend()
        case #selector(NSResponder.cancelOperation(_:)): onClose()
        default: return false
        }
        return true
    }
}
