import AppKit

/// What a panel or a tab shows instead of a list that has nothing, or couldn't load. It is one block in the middle of
/// the room under its bar, lifted 40 pt: an icon (28 pt at the chrome's weight, tertiary), a title, a line of what to
/// do, a command that fixes it (selectable, monospaced), and at most a button or two. An error is the same block with
/// a warning triangle.
@MainActor
public final class EmptyStateView: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let text = NSTextField(wrappingLabelWithString: "")
    private let fix = NSTextField(wrappingLabelWithString: "")
    private let buttons = NSStackView()
    private let stack = NSStackView()
    /// Whether the view has something to say (it may still be fading out when it hasn't).
    public private(set) var showing = false

    public init() {
        super.init(frame: .zero)
        icon.symbolConfiguration = .chrome(Metrics.iconEmpty)
        icon.contentTintColor = .tertiaryLabelColor
        title.font = .ui(TextSize.body, weight: .semibold)
        text.font = .ui(TextSize.body)
        text.textColor = .secondaryLabelColor
        fix.font = .uiMono(TextSize.caption)
        fix.textColor = .secondaryLabelColor
        fix.isSelectable = true
        for label in [title, text, fix] { label.alignment = .center }
        buttons.spacing = Metrics.gapWide
        buttons.setHuggingPriority(.defaultHigh, for: .horizontal)   // as wide as its buttons, so they're centred
        stack.setViews([icon, title, text, fix, buttons], in: .center)
        stack.orientation = .vertical
        stack.spacing = Metrics.gapWide
        stack.setCustomSpacing(Metrics.gap, after: title)   // a title and its line read as one
        centerLifted(stack)
        for label in [stack, title, text, fix] {
            label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -2 * Metrics.inset - 8).isActive =
                true
        }
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Goes away as the list comes back under it, faded rather than cut.
    private func leave() {
        guard showing else { return }
        showing = false
        fadeOut { [weak self] in self?.showing ?? false }
    }

    /// Shows the block; nil `title` hides it. `symbol` is an SF Symbol's name.
    public func show(
        _ title: String?, symbol: String? = nil, text: String? = nil, fix: String? = nil, buttons: [NSButton] = []
    ) {
        guard let title else { return leave() }
        if isHidden || !showing {
            fadeIn()   // fades in rather than flashing up over the list it replaces, or comes back from going
        } else if self.title.stringValue != title, window != nil {
            crossfade()   // from one state into the next ("No Changes" into an error)
        }
        showing = true
        self.title.stringValue = title
        self.text.stringValue = text ?? ""
        self.fix.stringValue = fix ?? ""
        // Kelp's own drawing where it has one (the checklist, CI's check), as the panel's icon does.
        icon.image = symbol.flatMap {
            Glyph.image($0, size: Metrics.iconEmpty + 4) ?? NSImage(systemSymbolName: $0, accessibilityDescription: nil)
        }
        icon.isHidden = icon.image == nil
        self.text.isHidden = (text ?? "").isEmpty
        self.fix.isHidden = (fix ?? "").isEmpty
        self.buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for button in buttons {
            button.bezelStyle = .push
            self.buttons.addArrangedSubview(button)
        }
        self.buttons.isHidden = buttons.isEmpty
    }

    /// Shows an error in the same place: what failed, what to do, and the command that fixes it.
    public func showError(_ title: String, text: String?, fix: String? = nil, buttons: [NSButton] = []) {
        show(title, symbol: "exclamationmark.triangle", text: text, fix: fix, buttons: buttons)
    }

    /// Fills `area` under `top` (its bar), over whatever the area shows when it has something.
    public func place(in area: NSView, under top: NSView? = nil) { pin(in: area, under: top) }

    /// The same block as a web page, for a web view that has nothing to show (a page that didn't load, a notebook that
    /// can't be read): the title and a line under it, centred and lifted as the view is. The text is plain, and it's
    /// escaped here. `link` is a way on under it.
    public static func html(_ title: String, text: String, link: (title: String, to: String)? = nil) -> String {
        let esc = { (raw: String) in
            raw.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
        let way = link.map {
            "<div style='margin-top:\(Int(Metrics.inset))px'><a style='color:-apple-system-blue' href='\($0.to)'>\(esc($0.title))</a></div>"
        }
        return
            "<html><head><meta name='color-scheme' content='light dark'></head><body style='margin:0;font:\(Int(TextSize.of(TextSize.body).rounded()))px -apple-system;"
            + "color:-apple-system-secondary-label;display:flex;height:100vh;align-items:center;justify-content:center;text-align:center'>"
            + "<div style='max-width:\(Int(Metrics.pageColumn))px;margin:0 \(Int(Metrics.inset) + 4)px \(2 * Int(Metrics.emptyLift))px'>"
            + "<div style='font-weight:600;color:-apple-system-label;margin-bottom:\(Int(Metrics.gap))px'>\(esc(title))</div>\(esc(text))\(way ?? "")</div></body></html>"
    }

    /// Clicks go through where the block has nothing (to the list under a hidden or transparent spot).
    override public func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || !showing ? nil : hit   // on its way out, a click is for what comes
    }
}

extension NSView {
    /// Adds `block` in the middle, lifted over it by `Metrics.emptyLift` while there's room; in a short area it slides
    /// down rather than past the top.
    func centerLifted(_ block: NSView) {
        block.translatesAutoresizingMaskIntoConstraints = false
        addSubview(block)
        let lifted = block.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -Metrics.emptyLift)
        lifted.priority = .defaultHigh
        NSLayoutConstraint.activate([
            block.centerXAnchor.constraint(equalTo: centerXAnchor), lifted,
            block.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Metrics.inset)
        ])
    }
}
