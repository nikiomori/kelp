import AppKit
import DesignKit

/// The list of what can go in at the cursor: a panel under it that never takes the keys, with the selected item's
/// documentation beside it. The text view sends it ↑ ↓ ↩ ⇥ and Esc while it's open.
@MainActor
final class CompletionList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    /// What the list is of: code to put in, in the code's font, or the blocks a page can have, as a menu's items.
    enum Look { case code, blocks }
    private static let docWidth: CGFloat = 280, mostDocLines = 12
    private let look: Look
    private var width: CGFloat { look == .code ? 380 : 262 }
    private var mostRows: Int { look == .code ? 9 : 12 }
    private let panel = NSPanel(
        contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    let table = NSTableView()
    private let doc = NSTextField(wrappingLabelWithString: "")
    private lazy var docCard: FloatingCard = {
        let padded = NSView()
        let inset = Metrics.inset
        padded.pin(doc, inset: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        return FloatingCard(padded, radius: Metrics.radiusMD)
    }()
    private let row = NSStackView()
    /// The list's height: its rows, whatever the docs beside it need (`place`).
    private var listHeight: NSLayoutConstraint?
    /// Where the list was asked for, for placing it again when the docs beside it change.
    private var caret = NSRect.zero
    private weak var parent: NSWindow?
    private(set) var items: [CodeEditor.Completion] = []
    var onAccept: ((CodeEditor.Completion) -> Void)?
    var isOpen: Bool { panel.isVisible }

    init(_ look: Look = .code) {
        self.look = look
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        let scroll = table.plainList("c")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scroll.autohidesScrollers = true
        let padded = NSView(), gap = Metrics.lineGap
        padded.pin(scroll, inset: NSEdgeInsets(top: gap, left: 0, bottom: gap, right: 0))
        let card = FloatingCard(padded, radius: Metrics.radiusMD)
        doc.font = .ui(TextSize.caption)
        doc.textColor = .secondaryLabelColor
        // Long docs are cut at their end rather than growing the panel down the screen.
        doc.maximumNumberOfLines = Self.mostDocLines
        doc.cell?.truncatesLastVisibleLine = true
        doc.preferredMaxLayoutWidth = Self.docWidth - 2 * Metrics.inset
        row.setViews([card, docCard], in: .leading)
        row.alignment = .top
        row.spacing = Metrics.gap
        panel.contentView = row
        card.widthAnchor.constraint(equalToConstant: width).isActive = true
        listHeight = card.heightAnchor.constraint(equalToConstant: 0)
        listHeight?.isActive = true
        docCard.widthAnchor.constraint(equalToConstant: Self.docWidth).isActive = true
    }

    /// Shows the list under `caret` (in screen coordinates), or over it when the screen ends first.
    func show(_ items: [CodeEditor.Completion], at caret: NSRect, in parent: NSWindow?) {
        self.items = items
        // A row fits the editor's line (its font and size, which Settings change), and grows with Text size too.
        let line = ceil(NSLayoutManager().defaultLineHeight(for: CodeEditor.font)) + CodeEditor.lineExtra
        table.rowHeight = look == .code ? max(TextSize.of(Metrics.row), line) : TextSize.of(Metrics.row)
        table.refillRows()
        guard !items.isEmpty else { return close() }
        self.caret = caret
        self.parent = parent
        select(0)
        if !panel.isVisible {
            parent?.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    func close() {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    var selected: CodeEditor.Completion? { items.indices.contains(table.selectedRow) ? items[table.selectedRow] : nil }

    func move(by offset: Int) {
        guard !items.isEmpty else { return }
        select((table.selectedRow + offset + items.count) % items.count)
    }

    private func select(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        showDoc()   // a row that stays selected over a reload posts no change
    }

    private func showDoc() {
        let text = selected?.documentation ?? ""
        doc.stringValue = text
        docCard.isHidden = text.isEmpty
        place()
    }

    /// Sizes the panel to the list's rows or the docs beside them, whichever is taller, keeping the list's edge at the
    /// caret: its top under it, or its bottom over it when the screen ends first.
    private func place() {
        let rows = CGFloat(min(items.count, mostRows)) * table.rowHeight + 2 * Metrics.lineGap
        listHeight?.constant = rows
        let height = docCard.isHidden ? rows : max(rows, docCard.fittingSize.height)
        let width = width + Metrics.gap + Self.docWidth
        var originY = caret.minY - height - Metrics.lineGap
        row.alignment = .top
        if let floor = parent?.screen?.visibleFrame.minY, caret.minY - rows - Metrics.lineGap < floor {
            originY = caret.maxY + Metrics.lineGap
            row.alignment = .bottom
        }
        panel.setFrame(NSRect(x: caret.minX, y: originY, width: width, height: height), display: true)
    }

    @objc private func clicked() { if let selected { onAccept?(selected) } }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    /// The chosen grey, as in every list that floats (`ListRowView`).
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ListRowView(selection: .fillSelected)
    }
    func tableViewSelectionDidChange(_ notification: Notification) { showDoc() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row], id = CompletionLine.id
        let line = tableView.makeView(withIdentifier: id, owner: nil) as? CompletionLine ?? CompletionLine(look)
        line.icon.image = look == .code ? .symbol(Self.symbol(item.kind), item.kind) : Self.block(item)
        line.label.stringValue = item.label
        line.label.font = look == .code ? CodeEditor.font : .ui(TextSize.row)   // code in its own font and size
        line.detail.stringValue = item.detail ?? ""
        line.detail.font = look == .code ? .ui(TextSize.caption) : .uiMono(TextSize.caption)
        return line
    }

    /// A block's icon: its `kind` names a symbol, or is the letters it shows (T, H1).
    private static func block(_ item: CodeEditor.Completion) -> NSImage {
        let kind = item.kind ?? ""
        guard (1...2).contains(kind.count) else { return .symbol(kind) }
        let words = NSMutableAttributedString(
            string: kind, attributes: [.font: NSFont.ui(TextSize.row, weight: .medium)])
        words.addAttribute(
            .font, value: NSFont.ui(TextSize.micro, weight: .semibold),
            range: NSRange(location: 1, length: words.length - 1))
        let image = NSImage(size: words.size(), flipped: false) { rect in
            words.draw(in: rect)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func symbol(_ kind: String?) -> String {
        switch kind {
        case "method", "function", "constructor": "function"
        case "class", "struct", "interface", "enum": "cube"
        case "property", "field", "variable", "constant", "value": "v.square"
        case "keyword": "textformat"
        case "snippet": "curlybraces"
        case "module", "folder", "file": "shippingbox"
        default: "abc"   // plain words: circle.dotted is an agent's ring elsewhere
        }
    }
}

/// A suggestion's row: its icon, its name and, at the end, its type. The table keeps it for the next suggestion there.
private final class CompletionLine: NSStackView {
    static let id = NSUserInterfaceItemIdentifier("completion")
    let icon = NSImageView(), label = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")

    init(_ look: CompletionList.Look) {
        super.init(frame: .zero)
        identifier = Self.id
        icon.contentTintColor = .secondaryLabelColor
        icon.symbolConfiguration = .chrome()
        if look == .blocks { icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true }
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        for view in [icon, label, NSView(), detail] { addArrangedSubview(view) }
        spacing = Metrics.gap
        edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
}
