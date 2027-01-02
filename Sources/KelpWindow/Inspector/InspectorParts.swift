// The inspector's parts: its view, the icon row's capsule, and a panel's icon with its count.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit

/// The inspector's view; a right-click on the band of the icon row opens the row's menu.
final class InspectorView: NSView {
    var rowMenu: ((NSEvent) -> NSMenu?)?
    /// Runs when the view comes on screen: in a window and not collapsed (a collapsed split view item is hidden).
    var onShow: (() -> Void)?
    /// Runs after each layout, to work out how many icons fit.
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }
    override func menu(for event: NSEvent) -> NSMenu? { rowMenu?(event) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onShow?()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        onShow?()
    }
}

/// A panel's icon, one segment of the capsule. A click shows the panel, and a drag moves the icon along the row
/// (`moved` gets the pointer's point in the row, `dropped` runs on release). The shown panel's icon sits on the same
/// grey as a chosen row.
final class PanelIcon: NSButton {
    var moved: ((NSPoint) -> Void)?
    var dropped: (() -> Void)?
    var contextMenu: ((NSEvent) -> NSMenu?)?
    /// Runs when the pointer rests on the icon a moment (the » opens its menu without a click).
    var rested: (() -> Void)?
    private let resting = Debounce()
    private var hover = false { didSet { needsDisplay = true } }

    convenience init(_ symbol: String, _ label: String) {
        self.init(.symbol(symbol, label, size: Metrics.segmentPoint), label)
    }
    convenience init(_ picture: NSImage, _ label: String) {
        self.init(frame: .zero)
        image = picture
        imagePosition = .imageOnly
        title = ""
        toolTip = label
        setAccessibilityLabel(label)
        isBordered = false
        setButtonType(.pushOnPushOff)
        wantsLayer = true
        symbolConfiguration = .chrome(Metrics.segmentPoint)
        imageScaling = .scaleProportionallyDown
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override var state: NSControl.StateValue {
        didSet {
            if state != oldValue, window != nil { crossfade(Motion.base) }   // brightens as the pill glides to it
            needsDisplay = true
        }
    }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let on = state == .on
        // No plate: the shown panel's icon is in full ink with the row's line under it (`CapsuleStack.chosen`), and
        // another brightens under the pointer, as a grey name in the sidebar does.
        fadeBackground(to: nil)
        contentTintColor = on || hover || isHighlighted ? .labelColor : .secondaryLabelColor
    }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
    /// The frame is the pill, with no alignment insets. AppKit's insets made the Files icon 29 pt tall where the others
    /// are 24 (PointerButton does the same).
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    /// The count badge sits over the pill's corner, so the icon doesn't clip. A button clips to its rounded layer (and
    /// sets this back to true on display).
    override var clipsToBounds: Bool {
        get { false }
        set {}
    }
    override func mouseEntered(with event: NSEvent) {
        hover = true
        guard let rested else { return }
        resting.after(Motion.hoverOpen) { rested() }   // as a hover card waits: passing over doesn't open it
    }
    override func mouseExited(with event: NSEvent) {
        hover = false
        resting.cancel()
    }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?(event) }

    override func mouseDown(with event: NSEvent) {
        resting.cancel()
        if event.modifierFlags.contains(.control), let shown = menu(for: event) {
            return NSMenu.popUpContextMenu(shown, with: event, for: self)
        }
        guard let window, let row = superview else { return super.mouseDown(with: event) }
        isHighlighted = true
        pressDown()   // held, it dips as every control does, and springs back when let go or dragged
        defer {
            isHighlighted = false
            pressUp()
        }
        var dragging = false, at = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            at = next.locationInWindow
            if next.type == .leftMouseUp { break }
            guard dragging || hypot(at.x - event.locationInWindow.x, at.y - event.locationInWindow.y) > 3 else {
                continue
            }
            if !dragging { pressUp() }
            dragging = true
            isHighlighted = false
            moved?(row.convert(at, from: nil))
        }
        if dragging {
            dropped?()
        } else if bounds.contains(convert(at, from: nil)) {
            sendAction(action, to: target)
        }
    }
}

/// A panel's mark on its icon (`PanelBadge`): its number in bare digits (`CountCapsule.icon`), or a `Dot`, red for a
/// failure. A new number rolls in while the digits stay in place.
/// Limit: at the Larger Text size a "99+" doesn't fit between its glyph and the next icon in a row, and its "9" stands
/// up to 3 pt over the glyph's edge, with nothing behind it. Two digits fit at every size, and a column has the room.
final class CountBadge: NSView {
    private let capsule = CountCapsule(.icon), dot = Dot(.systemGray)
    /// Keeps the count off the next icon in a row. Off in a column, which has no icon beside it.
    var beforeNext: NSLayoutConstraint?
    var badge: PanelBadge? {
        didSet {
            guard badge != oldValue else { return }
            if oldValue == nil {
                fadeIn()
            } else if badge == nil {   // the old mark fades as it was, in two thirds of the time a new one comes in
                return fadeOut(Motion.fast * 2 / 3, timing: nil) { [weak self] in self?.alphaValue != 0 }
            }
            let number = badge.flatMap { $0.count > 0 ? $0.count : nil }
            if let number { capsule.roll(to: number) }
            capsule.alert = badge?.alert == true
            dot.color = badge?.alert == true ? .systemRed : .systemGray
            capsule.isHidden = number == nil
            dot.isHidden = number != nil
            wide.isActive = number != nil
            narrow.isActive = number == nil
        }
    }
    /// As wide as what shows: the capsule with its digits, or the dot.
    private lazy var wide = widthAnchor.constraint(equalTo: capsule.widthAnchor)
    private lazy var narrow = widthAnchor.constraint(equalTo: dot.widthAnchor)
    init() {
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        for part in [capsule, dot] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: leadingAnchor),
                part.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        heightAnchor.constraint(equalTo: capsule.heightAnchor).isActive = true
        wide.isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }   // clicks go to the icon
}
