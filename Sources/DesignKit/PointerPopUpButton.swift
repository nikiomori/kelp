import AppKit

/// A borderless pop-up (a panel's title words that pick what it lists). The hover grey fades in under the pointer, as
/// a `PointerButton`'s does, and its menu answers the press.
@MainActor
open class PointerPopUpButton: NSPopUpButton {
    private var hovering = false { didSet { if hovering != oldValue { showFill() } } }
    /// True while its menu is open.
    var menuOpen = false { didSet { if menuOpen != oldValue { showFill() } } }
    /// The standard look, which the chrome's menu buttons move to: the title in the row font, which follows Text size,
    /// and the pressed grey while the menu is open. It doesn't dip, because the menu covers the moment. Off, the title
    /// keeps the system's 13 pt and the button greys only under the pointer.
    public var isStandard = false { didSet { if isStandard { font = .ui(TextSize.row) } } }

    override public init(frame: NSRect, pullsDown: Bool) {
        super.init(frame: frame, pullsDown: pullsDown)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Metrics.radiusSM
        layer?.cornerCurve = .continuous
        trackPointer(.activeInActiveApp)
    }
    public convenience init() { self.init(frame: .zero, pullsDown: false) }
    required public init?(coder: NSCoder) { fatalError() }

    /// A control's height at least (`Metrics.control`), so its plate is as tall as the buttons' beside it.
    override open var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width, height: max(size.height, TextSize.of(Metrics.control)))
    }

    private func showFill() {
        let held = menuOpen && isStandard
        fadeBackground(to: .controlFill(rest: nil, hovering: hovering, pressed: held, enabled: isEnabled), held: held)
    }

    override open func mouseEntered(with event: NSEvent) { hovering = true }
    override open func mouseExited(with event: NSEvent) { hovering = false }
    override open func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
    }
    /// Its choices open in Kelp's card, as every menu button's do.
    override open func mouseDown(with event: NSEvent) { openCard() }
    override open func performClick(_ sender: Any?) { openCard() }   // Space, with Full Keyboard Access
    private func openCard() {
        guard isEnabled, let menu else { return }
        menuOpen = true
        MenuCard.show(menu, below: self, titled: pullsDown, pick: { [weak self] in self?.pick($0) }) { [weak self] in
            guard let self else { return }
            menuOpen = false
            hovering = pointerInside
        }
    }

    /// Takes the item, as macOS does once its menu closes. The action AppKit gives an item without one of its own does
    /// nothing outside that menu: the button chooses the item and sends its own action.
    func pick(_ item: NSMenuItem) {
        guard item.target === cell else { return MenuCard.send(item) }
        select(item)
        sendAction(action, to: target)
    }
}
