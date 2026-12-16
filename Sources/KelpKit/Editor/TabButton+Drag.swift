import AppKit
import DesignKit

/// A tab pressed, chosen, or dragged to another place in its strip, to another pane or out of the window.
extension TabButton {
    // Held, a tab dips as every control does; let go, it springs back. A drag lifts it first (`mouseDragged`).
    override func mouseDown(with event: NSEvent) {
        strip?.hoverCard?.close()
        pressDown()
        if let id = item?.id { strip?.onSelect?(id) }
    }
    override func mouseUp(with event: NSEvent) { pressUp() }
    override func accessibilityPerformPress() -> Bool {
        if let id = item?.id { strip?.onSelect?(id) }
        return true
    }
    override func otherMouseUp(with event: NSEvent) { closeTapped() }
    override func menu(for event: NSEvent) -> NSMenu? {
        strip?.hoverCard?.close()
        return item.flatMap { strip?.onMenu?($0.id) }
    }
    override func mouseDragged(with event: NSEvent) {
        pressUp()   // the session that follows takes the mouse-up
        guard let id = item?.id else { return }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(id, forType: .kelpTab)
        let dragItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        dragItem.setDraggingFrame(bounds, contents: snapshot())
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }
    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .move }
}
