import AppKit
import DesignKit
import Markdown

/// The card under a link the caret is in: its address to change, Open and Remove. The link's words are typed on the
/// page itself.
@MainActor
final class LinkCard: NSView, NSTextFieldDelegate {
    private static let width: CGFloat = 344, inset: CGFloat = 14, height: CGFloat = 38
    let field = NSTextField()
    private let open = TextButton(String(localized: "Open")), remove = TextButton(String(localized: "Remove"))
    private weak var text: EditorTextView?
    private(set) var span: PageMap.Span?

    init(_ text: EditorTextView) {
        self.text = text
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .ui(TextSize.body)
        field.placeholderString = String(localized: "Address")
        field.setAccessibilityLabel(String(localized: "Address"))
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        open.onClick = { [weak self] in self?.openLink() }
        remove.onClick = { [weak self] in self?.removeLink() }
        let row = NSStackView(views: [field, open, remove])
        row.spacing = Metrics.gapTight
        row.setCustomSpacing(Metrics.gapWide, after: field)
        row.edgeInsets = NSEdgeInsets(top: 0, left: Self.inset, bottom: 0, right: Metrics.gap)
        pin(FloatingCard(row))
        isHidden = true
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Link"))
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    override var isFlipped: Bool { true }

    var address: String { if case .link(let address)? = span?.style { address } else { "" } }

    /// Shows the card under `line`, for the link `span`.
    func show(_ span: PageMap.Span, under line: NSRect) {
        guard let text else { return }
        // An address by itself is its own words: it's changed on the page.
        let isBare = span.range == span.inner
        let isNew = self.span?.style != span.style
        self.span = span
        if isNew || field.currentEditor() == nil { field.stringValue = Self.shown(address) }
        field.isEditable = !isBare && text.isEditable
        remove.isHidden = isBare || !text.isEditable
        if superview !== text { text.addSubview(self) }
        let most = max(0, text.bounds.width - frame.width - Metrics.gapWide)
        setFrameOrigin(NSPoint(x: min(max(Metrics.gapWide, line.minX), most), y: line.maxY + Metrics.gapTight))
        if isHidden {
            isHidden = false
            fadeIn()
        }
    }

    func close() {
        span = nil
        guard !isHidden else { return }
        isHidden = true
    }

    /// Puts the caret in the address, for a link just made.
    func edit() { window?.makeFirstResponder(field) }

    private func openLink() {
        let address = address
        guard !address.isEmpty else { return NSSound.beep() }
        text?.editor?.onLink?(address)
    }

    private func removeLink() {
        guard let text, let span else { return }
        let caret = text.selectedRange().location - span.inner.location
        text.make(text.writer.link(span.inner, to: nil))
        // The caret stays in its word, not the words selected.
        text.setSelectedRange(NSRange(location: text.selectedRange().location + max(0, caret), length: 0))
        leave()
    }

    private func leave() {
        close()
        if let text, let window, window.firstResponder !== text { window.makeFirstResponder(text) }
    }

    /// Writes the address typed; an empty one takes the link off.
    private func commit() {
        guard let text, let span else { return }
        let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard typed != Self.shown(address) || typed.isEmpty else { return leave() }
        guard !typed.isEmpty else { return removeLink() }
        let caret = text.selectedRange().location - span.inner.location
        text.make(text.writer.link(span.inner, to: whole(typed)))
        text.setSelectedRange(NSRange(location: text.selectedRange().location + max(0, caret), length: 0))
        leave()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)): commit()
        case #selector(cancelOperation(_:)):
            if address.isEmpty { removeLink() } else { leave() }
        default: return false
        }
        return true
    }

    // MARK: Addresses

    /// An address as the card shows it: `https://` goes without saying.
    static func shown(_ address: String) -> String {
        address.hasPrefix("https://") ? String(address.dropFirst("https://".count)) : address
    }

    /// The address typed, with the `https://` it goes without: not for a file beside this one, a heading or another
    /// scheme.
    private func whole(_ typed: String) -> String {
        guard let folder = text?.editor?.url.deletingLastPathComponent() else { return typed }
        let first = typed.prefix { $0 != "/" }
        let isFile = FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(typed.removingPercentEncoding ?? typed).path)
        let isPlace = typed.hasPrefix("#") || typed.hasPrefix("/") || typed.hasPrefix(".") || typed.contains(":")
        return isPlace || isFile || !first.contains(".") ? typed : "https://" + typed
    }
}

extension EditorTextView {
    /// Shows the card when the caret goes into a link by a key or a click, and keeps it while the link is typed in. A
    /// search that found words of an address shows it too: they're on the card only.
    func showLinkCard() {
        let selected = selectedRange()
        let isFound = selected.length > 0 && (selected.location..<NSMaxRange(selected)).allSatisfy(page.map.isHidden)
        guard page.isOn, selected.length == 0 || isFound, let span = writer.link(at: selected.location) else {
            linkCard?.close()
            return
        }
        guard isFound || (page.settles || linkCard?.isHidden == false) && window?.firstResponder === self else {
            return
        }
        let card = linkCard ?? LinkCard(self)
        linkCard = card
        card.show(span, under: lineRect(at: selectedRange().location).at(caretRect(at: selectedRange().location).minX))
    }

    /// Makes the selection a link, or takes the link off words that are one. A new link's card opens for its address.
    func linkOnPage() {
        if let span = writer.link(at: selectedRange().location), selectedRange().length == 0 || span.range != span.inner
        {
            page.settles = true
            showLinkCard()
            page.settles = false
            linkCard?.edit()
            return
        }
        guard selectedRange().length > 0, make(writer.link(selectedRange(), to: "")) else { return NSSound.beep() }
        window?.makeFirstResponder(self)
        page.settles = true
        setSelectedRange(NSRange(location: selectedRange().location + 1, length: 0))
        page.settles = false
        linkCard?.edit()
    }
}

extension NSRect {
    /// The same line, from `x` on.
    fileprivate func at(_ x: CGFloat) -> NSRect { NSRect(x: x, y: minY, width: width, height: height) }
}
