import AppKit

/// A borderless pop-up (a panel's title words that pick what it lists). The hover grey fades in under the pointer, as
/// a `PointerButton`'s does, and its menu answers the press.
@MainActor
open class PointerPopUpButton: NSPopUpButton {
    private var area: NSTrackingArea?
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
    }
    public convenience init() { self.init(frame: .zero, pullsDown: false) }
    required public init?(coder: NSCoder) { fatalError() }

    private func showFill() {
        let held = menuOpen && isStandard
        fadeBackground(to: .controlFill(rest: nil, hovering: hovering, pressed: held, enabled: isEnabled), held: held)
    }

    override open func updateTrackingAreas() {
        super.updateTrackingAreas()
        area = retracked(area, .activeInActiveApp)
    }
    override open func mouseEntered(with event: NSEvent) { hovering = true }
    override open func mouseExited(with event: NSEvent) { hovering = false }
    override open func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
    }
    /// The menu tracks the pointer until it closes, and the exit from the button goes to it.
    /// Limit: a menu opened from the keyboard (Space with Full Keyboard Access) shows no pressed grey.
    override open func mouseDown(with event: NSEvent) {
        menuOpen = true
        CATransaction.flush()   // the grey shows before the menu's own loop takes over
        super.mouseDown(with: event)
        menuOpen = false
        hovering = pointerInside
    }
}
