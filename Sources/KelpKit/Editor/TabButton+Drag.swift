import AppKit
import DesignKit

/// A tab dragged to another place in its strip, to another pane or out of the window.
extension TabButton {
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
