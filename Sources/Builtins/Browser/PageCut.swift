// "Send Part of This Page…": the user drags a frame over a page, and what is in it goes to an agent as a picture, with
// what they write in the field under it (PageWords.swift).
import AppKit
import DesignKit
import KelpKit

extension BrowserTab {
    /// Whether there is something to take a part of, and someone to send it to.
    var canSendPart: Bool {
        home != nil && page.url.map { !$0.absoluteString.hasPrefix(PlaceTabs.blank) } == true
            && AskChoices(app).first != nil
    }
    /// Asks for a frame over the page. The user's agent gets it, or a new chat while that asks something.
    func sendPart() {
        guard canSendPart, let home else { return }
        let agent = home.agent.flatMap { $0.status == .waiting ? nil : $0 }
        let choices = AskChoices(app)
        let target =
            agent.map { AskChoices.Target.chat($0.id, title: $0.displayTitle) }
            ?? choices.newChat ?? choices.first
        if let target { words.cut(for: target) }
    }
}

/// Lies over a page while a part of it is chosen: the page is dimmed outside the frame the user drags. The page gets no
/// clicks meanwhile and doesn't scroll.
@MainActor
final class PageCut: NSView {
    /// A smaller frame is a slip of the hand.
    private static let least = Metrics.iconSlot
    private let dim = CAShapeLayer(), edge = CAShapeLayer(), line = CAShapeLayer()
    /// Where the drag began, and the frame there was before it.
    private var start: NSPoint?, before: NSRect?
    /// The frame, in the page's view.
    private(set) var part: NSRect?
    var onPart: (NSRect) -> Void = { _ in }, onCancel: () -> Void = {}
    /// Not while the part is on its way: the frame shows what was sent.
    var canDrag: () -> Bool = { true }

    init(over web: NSView) {
        super.init(frame: web.frame)
        wantsLayer = true
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.overPage.cgColor
        // A dark hair round the white line, so it is seen on a white page too.
        for (shape, color, width) in [
            (edge, NSColor.overPicture, Metrics.underline + 2 * Metrics.hairline), (line, .white, Metrics.underline)
        ] {
            (shape.fillColor, shape.strokeColor, shape.lineWidth) = (nil, color.cgColor, width)
        }
        for shape in [dim, edge, line] { layer?.addSublayer(shape) }
        trackPointer([.mouseMoved, .activeInKeyWindow])
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel(String(localized: "Drag a frame over a part of the page"))
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        draw()
    }
    private func draw() {
        let around = CGMutablePath()
        around.addRect(bounds)
        if let part { around.addRect(part) }
        CATransaction.still {
            dim.path = around
            for shape in [edge, line] { shape.path = part.map { CGPath(rect: $0, transform: nil) } }
        }
    }

    // MARK: the mouse

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }   // the page under it sets its own

    override func mouseDown(with event: NSEvent) {
        guard canDrag() else { return }
        window?.makeFirstResponder(self)
        (start, before) = (place(event), part)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = place(event)
        part = NSRect(
            x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        draw()
    }
    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        guard let part, part != before else { return }
        if min(part.width, part.height) >= Self.least { return onPart(part) }
        self.part = before
        draw()
    }
    /// Where the pointer is, or the nearest place on the page.
    private func place(_ event: NSEvent) -> NSPoint {
        let at = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(at.x, 0), bounds.width), y: min(max(at.y, 0), bounds.height))
    }

    // MARK: the keys

    override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    override func doCommand(by selector: Selector) {
        if selector == #selector(cancelOperation(_:)) { onCancel() }
    }
    override func insertText(_ insertString: Any) {}   // the page isn't typed in meanwhile
}
