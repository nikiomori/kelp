// A palette row's views, made once and filled again as rows scroll in (the table keeps them for reuse).
import AppKit
import Core
import DesignKit

/// The row for one item. It shows the item's icon (or an agent's state), the title, where the item is in grey, a
/// command's shortcut, what goes on the right (⌘1–⌘6, a setting's value), a built-in's view, and a tick on the choice
/// in effect.
@MainActor
final class QuickOpenCell: PaletteCell {
    static let id = NSUserInterfaceItemIdentifier("quickOpen.item")
    let image = NSImageView()
    let mark = StatusMark(.menu)
    private let markBox = NSView()
    let title = NSTextField(labelWithString: "")
    /// A terminal's folder beside a namesake, dimmed right after the title (" — apps/web").
    let folder = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let key = NSTextField.keyHint("")
    let kind = NSTextField(labelWithString: "")
    /// After a setting's value: its choices open from the row. A drawn chevron, as everywhere else, not a typed "›".
    let chevron = NSImageView(image: .symbol("chevron.right"))
    let tick = NSImageView(image: .symbol("checkmark", String(localized: "Current")))
    private let stack = NSStackView()
    private var accessory: NSView?

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        image.contentTintColor = .secondaryLabelColor
        mark.translatesAutoresizingMaskIntoConstraints = false
        markBox.addSubview(mark)
        title.lineBreakMode = .byTruncatingTail
        folder.font = .ui(TextSize.body)
        folder.textColor = .secondaryLabelColor
        folder.setContentHuggingPriority(.required, for: .horizontal)
        folder.setContentCompressionResistancePriority(.init(255), for: .horizontal)
        detail.font = .ui(TextSize.row)
        detail.textColor = .secondaryLabelColor
        kind.font = .ui(TextSize.caption)
        kind.textColor = .secondaryLabelColor
        tick.contentTintColor = .themeAccent
        chevron.symbolConfiguration = .chrome(Metrics.iconTiny)
        chevron.contentTintColor = .secondaryLabelColor
        key.setContentHuggingPriority(.required, for: .horizontal)
        // One line, as in Xcode's Open Quickly: the name, then where it is in grey, which is cut first.
        title.setContentCompressionResistancePriority(.init(260), for: .horizontal)
        title.setContentHuggingPriority(.required, for: .horizontal)
        detail.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        detail.setContentHuggingPriority(.init(1), for: .horizontal)   // takes the row's width, so the shortcut sits at its end
        for v in [image, markBox, title, folder, detail, key, kind, chevron, tick] { stack.addArrangedSubview(v) }
        stack.detachesHiddenViews = true
        stack.spacing = Metrics.gapWide
        stack.distribution = .fill
        // Puts the icon at the palette's one left edge, and the shortcut as far from the right (QuickOpen's layout).
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.gapWide, bottom: 0, right: Metrics.gapWide)
        for v in [kind, chevron, tick] { v.setContentHuggingPriority(.required, for: .horizontal) }
        let slot = TextSize.of(Metrics.iconMenu)   // the icon of a big menu row, as the palette's rows are
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: slot), markBox.widthAnchor.constraint(equalToConstant: slot),
            mark.centerXAnchor.constraint(equalTo: markBox.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: markBox.centerYAnchor),
            markBox.heightAnchor.constraint(equalToConstant: slot)
        ])
        pin(stack)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Shows the item's icon, or an agent's state while there's something to see (as on the agent's tab).
    func show(lead icon: NSImage?, session: Session?) {
        let state =
            session.map { [.working, .waiting, .error].contains($0.status) || ($0.status == .done && $0.unread) }
            ?? false
        markBox.isHidden = !state
        image.isHidden = state
        image.image = icon
        guard let session, state else { return }
        // The cell had another row before. That chat's mark goes at once: this one doesn't fade in over it.
        (mark.isHidden, mark.status) = (true, nil)
        mark.follow(session)
        mark.unread = session.unread
        mark.status = session.status
        mark.layer?.removeAnimation(forKey: kCATransition)
    }

    /// Shows a terminal's folder right after its title, or nothing.
    func show(folder text: String?) {
        folder.stringValue = text.map { " — " + $0 } ?? ""
        folder.isHidden = text == nil
        stack.setCustomSpacing(text == nil ? Metrics.gapWide : 0, after: title)
    }

    /// Shows a built-in's view at the end, before the tick, and removes the view the reused row had.
    func show(accessory view: NSView?) {
        accessory?.removeFromSuperview()
        accessory = view
        if let view {
            stack.insertArrangedSubview(
                view, at: stack.arrangedSubviews.firstIndex(of: tick) ?? stack.arrangedSubviews.count)
        }
    }
}
