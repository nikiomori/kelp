// What the rows of the browser's list share: being dragged, closed and typed over.
import AppKit
import DesignKit

/// A row that can be dragged. It is a control, so a drag on it moves the row and not the window.
@MainActor
class PlaceRow: PointerControl {
    var onDrag: ((NSEvent, _ ended: Bool) -> Void)?
    var items: () -> NSMenu? = { nil }
    /// Where it is held, in the window.
    private(set) var pressedAt: NSPoint?
    private var dragging = false

    var onClose: () -> Void = {}
    /// What its button does, which is there under the pointer: "−" lets go of what is open, "✕" closes the row itself.
    var ending: BrowserPlace.Ending? {
        didSet {
            close.image = .symbol(ending == .sleep ? "minus" : "xmark", size: Metrics.iconTiny)
            needsLayout = true
        }
    }
    let close = IconButton(nil, tip: "", target: nil, action: nil)
    /// Set while the row's name is typed over.
    fileprivate(set) var naming: NameEditor?
    /// `done` gets nil when the name stays: what it's called may have changed since.
    func edit(_ label: NSTextField, _ done: @escaping (String?) -> Void) {
        guard naming == nil else { return }
        naming = NameEditor(label) { [weak self] name in
            self?.naming = nil
            done(name)
        }
    }
    /// Whether the last click on any row's button put its page to sleep: that row can go, and another stand there.
    private static var slept = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        close.onClick = { [weak self] in self?.end(NSApp.currentEvent) }
        onHover = { [weak self] _ in self?.needsLayout = true }
        addSubview(close)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The second click of a double one doesn't close what the first put to sleep.
    func end(_ event: NSEvent?) {
        let again = event.map { [.leftMouseUp, .otherMouseUp].contains($0.type) && $0.clickCount > 1 } == true
        if again, Self.slept { return }
        Self.slept = ending == .sleep
        if ending != nil { onClose() }
    }
    /// Puts the button at the row's end, and returns where what stands before it ends.
    func layClose() -> CGFloat {
        let slot = Metrics.iconSlot, end = bounds.width - Metrics.gap
        close.isHidden = ending == nil || !hovering
        close.frame = NSRect(x: end - slot, y: (bounds.height - slot) / 2, width: slot, height: slot)
        return close.isHidden ? end : end - slot - Metrics.iconGap
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { end(event) } else { super.otherMouseUp(with: event) }
    }

    /// The row takes the mouse itself, but on its buttons. The window sends a whole drag to what it began on, and when
    /// that's hidden (a tile has no name, a page that loads no icon) nothing hears where it ends.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let name = naming?.hit(point, in: self) { return name }
        let hit = super.hitTest(point)
        return hit == nil || hit is NSButton ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        (pressedAt, dragging) = (event.locationInWindow, false)   // a chat takes a drag without a mouse-up here
        super.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let from = pressedAt, let onDrag else { return super.mouseDragged(with: event) }
        let now = event.locationInWindow
        if !dragging {
            guard hypot(now.x - from.x, now.y - from.y) >= Metrics.gapTight else { return }
            dragging = true
            letGo()
        }
        onDrag(event, false)
    }
    /// Let go after a drag, it isn't a click.
    override func mouseUp(with event: NSEvent) {
        defer { (dragging, pressedAt) = (false, nil) }
        if dragging { onDrag?(event, true) } else { super.mouseUp(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { items() }
}
