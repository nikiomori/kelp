import AppKit

/// An edge pulled to make what is beside it wider or narrower, or a level one, taller or lower.
@MainActor
public final class SideGrip: NSView {
    /// Where the edge is pulled to, in the view it is on, and that it was let go.
    public var onDrag: (NSPoint) -> Void = { _ in }, onEnd: () -> Void = {}
    /// What a double-click does, and an arrow key (-1 or 1), for an edge that has a name for VoiceOver.
    public var onDouble: () -> Void = {}, onStep: (Int) -> Void = { _ in }
    public var isLevel = false
    /// How far from the edge's middle it was taken, so it doesn't jump under the pointer. nil: it isn't pulled.
    private var held: NSSize?, pulled = false
    /// The pill that shows it can be pulled. It takes the accent under the pointer.
    private var handle: FillStack?

    public init() { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the handle, on an edge the user is meant to find.
    public func showHandle() {
        guard handle == nil else { return }
        let pill = FillStack()
        pill.fill = .tertiaryLabelColor
        pill.layer?.cornerRadius = Metrics.handle.width / 2
        pill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: centerXAnchor),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: Metrics.handle.width),
            pill.heightAnchor.constraint(equalToConstant: Metrics.handle.height)
        ])
        handle = pill
        _ = trackPointer(.activeInActiveApp)
    }
    override public func mouseEntered(with event: NSEvent) { handle?.fill = .controlAccentColor }
    override public func mouseExited(with event: NSEvent) {
        if held == nil { handle?.fill = .tertiaryLabelColor }
    }
    override public func resetCursorRects() {
        addCursorRect(bounds, cursor: isLevel ? .resizeUpDown : .resizeLeftRight)
    }
    override public var mouseDownCanMoveWindow: Bool { false }
    /// The handle is only drawn.
    override public func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    /// The Tab key gets to an edge with a name. A click leaves the keys where they are.
    override public var acceptsFirstResponder: Bool {
        accessibilityLabel() != nil && NSApp.currentEvent?.type != .leftMouseDown
    }
    override public var focusRingMaskBounds: NSRect { handle?.frame ?? bounds }
    override public func drawFocusRingMask() { focusRingMaskBounds.fill() }

    override public func mouseDown(with event: NSEvent) {
        pulled = false
        guard event.clickCount < 2 else { return onDouble() }   // a hand that shakes doesn't pull it off again
        let at = convert(event.locationInWindow, from: nil)
        held = NSSize(width: at.x - bounds.midX, height: at.y - bounds.midY)
    }
    override public func mouseDragged(with event: NSEvent) {
        guard let superview, let held else { return }
        pulled = true
        let at = superview.convert(event.locationInWindow, from: nil)
        onDrag(NSPoint(x: at.x - held.width, y: at.y - held.height))
    }
    override public func mouseUp(with event: NSEvent) {
        held = nil
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { mouseExited(with: event) }
        if pulled { onEnd() }
    }
    override public func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case isLevel ? .upArrow : .leftArrow: onStep(-1)
        case isLevel ? .downArrow : .rightArrow: onStep(1)
        default: super.keyDown(with: event)
        }
    }
}
