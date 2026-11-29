// The inspector's parts: its view, the icon row's capsule, and a panel's icon with its count.
import AppKit
import Core
import DesignKit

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

extension InspectorController {
    /// On macOS 26, puts the row on a glass capsule (with the capsule's own fill off); before that, the row has only
    /// its soft fill. The glass sits behind the row, not around it, because as the glass's content the row was clipped
    /// to the glass, and a column's count badges were clipped with it.
    static func glass(around row: CapsuleStack) -> NSView {
        guard #available(macOS 26, *) else { return row }
        let bar = NSView(), capsule = NSGlassEffectView()
        capsule.cornerRadius = Metrics.segmentCapsule / 2
        row.filled = false
        for v in [capsule, row] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
                v.topAnchor.constraint(equalTo: bar.topAnchor),
                v.bottomAnchor.constraint(equalTo: bar.bottomAnchor)
            ])
        }
        return bar
    }
}

/// A soft capsule behind a row of icons: the inspector's panel icons, or a pane's new-agent and "+" buttons.
final class CapsuleStack: NSStackView {
    /// Whether the capsule draws its fill. It is off inside glass, because the glass is then the capsule.
    var filled = true { didSet { needsDisplay = true } }
    /// The icon shown on the chosen grey. One pill sits under the icons and moves from one to the next (with the
    /// `Motion.soft` curve), as a segmented control's pill does on macOS 26. nil means none is chosen (a pane's
    /// buttons).
    var chosen: NSView? {
        didSet {
            guard chosen !== oldValue else { return }
            // The pill is a layer of its own. The layer is asked for here, never in layout, because a pane's capsule
            // (nothing chosen) lost its round ends when layout gave it a new layer after rounding the old one.
            wantsLayer = true
            place(moving: oldValue?.superview === self && window != nil)
        }
    }
    private let pill = CALayer()
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = filled ? NSColor.fillRest.cgColor : nil
        pill.backgroundColor = NSColor.fillSelected.cgColor   // drawing runs in the view's appearance
    }
    private func place(moving: Bool) {
        guard let layer, chosen != nil || pill.superlayer != nil else { return }   // a pane's buttons have no pill
        if pill.superlayer !== layer { layer.insertSublayer(pill, at: 0) }
        let frame = chosen.flatMap { $0.superview === self && !$0.isHidden ? $0.frame : nil }
        let from = pill.isHidden ? nil : pill.presentation()?.frame ?? pill.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.isHidden = frame == nil
        if let frame, pill.frame != frame {   // a layout during a move lets the move go on
            pill.frame = frame
            pill.cornerRadius = min(frame.width, frame.height) / 2
        }
        CATransaction.commit()
        guard moving, let from, let frame, from != frame, !Motion.reduced else { return }
        for (key, old, new) in [
            ("position", NSValue(point: NSPoint(x: from.midX, y: from.midY)), NSValue(point: pill.position)),
            ("bounds", NSValue(rect: NSRect(origin: .zero, size: from.size)), NSValue(rect: pill.bounds))
        ] {
            let move = CABasicAnimation(keyPath: key)
            move.fromValue = old
            move.toValue = new
            move.duration = Motion.base
            move.timingFunction = Motion.soft
            pill.add(move, forKey: key)
        }
    }
    /// The capsule doesn't clip, so a column's count badges can hang past its edge (`PanelIcon` lets them out of the
    /// icon).
    override var clipsToBounds: Bool {
        get { false }
        set {}
    }
    override func layout() {
        super.layout()
        place(moving: false)
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2   // a row or a column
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
    private var held: (menu: NSMenu, area: NSRect, leftAt: Date?)?
    private var hover = false { didSet { needsDisplay = true } }

    convenience init(_ symbol: String, _ label: String) {
        self.init(frame: .zero)
        image = .symbol(symbol, label, size: Metrics.segmentPoint)
        imagePosition = .imageOnly
        title = ""
        toolTip = label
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
        // Chosen is one grey everywhere (sidebar rows, tabs, Settings), in glass too, because a white bubble said it a
        // second way. The capsule draws that grey under the chosen icon (`CapsuleStack.chosen`) so it can move. A held
        // icon darkens.
        fadeBackground(to: isHighlighted ? .fillSelected : hover && !on ? .fillHover : nil, held: isHighlighted)
        contentTintColor = on ? .labelColor : .secondaryLabelColor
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

    /// Pops `menu` up under the icon. With `closingWhenLeft`, the menu closes a moment after the pointer is off both
    /// the icon and the menu. Menu tracking delivers no mouse-exited, so a timer on the tracking run loop checks while
    /// the menu is open.
    func popUp(_ menu: NSMenu, closingWhenLeft: Bool) {
        let at = NSPoint(x: 0, y: bounds.height + 4)
        guard closingWhenLeft, let window else {
            menu.popUp(positioning: nil, at: at, in: self)
            return refreshHover()
        }
        let icon = window.convertToScreen(convert(bounds, to: nil)), size = menu.size
        let below = NSRect(x: icon.minX, y: icon.minY - 4 - size.height, width: size.width, height: size.height + 4)
        held = (menu, icon.union(below), nil)
        let watch = Timer(timeInterval: Motion.stagger, repeats: true) { [weak self] _ in
            // Timer on the main run loop: it fires on the main thread.
            MainActor.assumeIsolated { self?.checkHeld() }
        }
        RunLoop.main.add(watch, forMode: .eventTracking)
        menu.popUp(positioning: nil, at: at, in: self)
        refreshHover()
        watch.invalidate()
        held = nil
    }

    private func checkHeld() {
        guard let view = held else { return }
        // When macOS moved the menu to fit the screen, the pointer still counts as on it while one of its items is lit.
        if view.area.contains(NSEvent.mouseLocation) || view.menu.highlightedItem != nil {
            held?.leftAt = nil
        } else if let left = view.leftAt {
            if Date().timeIntervalSince(left) >= Motion.hoverClose { view.menu.cancelTracking() }
        } else {
            held?.leftAt = Date()
        }
    }

    /// Sets the hover grey from where the pointer is now, because the menu's tracking swallowed mouse-exited.
    private func refreshHover() {
        guard let window else { return }
        hover = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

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

/// A panel's mark on its icon (`PanelBadge`): its number on a count's badge (`CountCapsule.badge`), or a `Dot`, red for
/// a failure. A new number rolls in while the capsule stays in place. On the chosen icon a ring in the capsule's colour
/// sets the badge off the chosen pill, which it overlaps.
final class CountBadge: NSView {
    private let capsule = CountCapsule(.badge), dot = Dot(.systemGray)
    /// The capsule's ring, and a solid base under it: a wide count (or one at a larger Text size) sits on the glyph,
    /// and through the see-through grey the glyph's strokes showed behind the digits.
    private let ring = CALayer(), ringFill = CALayer(), base = CALayer()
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
            needsDisplay = true
        }
    }
    /// True on the chosen icon, where the ring shows.
    var chosen = false { didSet { if chosen != oldValue { needsDisplay = true } } }
    init() {
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        ring.addSublayer(ringFill)
        for layer in [ring, base] { self.layer?.addSublayer(layer) }
        for part in [capsule, dot] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            NSLayoutConstraint.activate([
                part.centerXAnchor.constraint(equalTo: centerXAnchor),
                part.centerYAnchor.constraint(equalTo: centerYAnchor),
                part.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
                part.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor)
            ])
        }
        // As wide as what shows: the capsule's digits, or the dot.
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalTo: capsule.widthAnchor).withPriority(
                NSLayoutConstraint.Priority.defaultLow.rawValue),
            heightAnchor.constraint(equalTo: capsule.heightAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }   // clicks go to the icon
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let plate = capsule.isHidden ? .zero : capsule.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = plate
        base.cornerRadius = plate.height / 2
        base.backgroundColor = NSColor.windowBackgroundColor.cgColor
        // The ring is the icon row's capsule (its fill on the same solid base), as wide as a drawn ring's stroke.
        ring.frame = plate.insetBy(dx: -Metrics.stroke, dy: -Metrics.stroke)
        ringFill.frame = ring.bounds
        for layer in [ring, ringFill] { layer.cornerRadius = ring.frame.height / 2 }
        ring.backgroundColor = NSColor.windowBackgroundColor.cgColor
        ringFill.backgroundColor = NSColor.fillRest.cgColor
        ring.isHidden = !chosen || plate.isEmpty
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        needsDisplay = true
    }
}
