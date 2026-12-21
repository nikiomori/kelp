// The sidebar's hover cards: the row under the pointer opens its card, and the project it is in glows.
import AppKit

extension SidebarController {
    override func mouseMoved(with event: NSEvent) {
        // A row scrolled out of the list, under the foot (Machines, the plan limits), is not under the pointer.
        let inList = scroll.bounds.contains(scroll.convert(event.locationInWindow, from: nil))
        let mine = inList && windowUnderPointer() == view.window?.windowNumber
        let row = mine ? outline.row(at: outline.convert(event.locationInWindow, from: nil)) : -1
        glowing = row >= 0 && renaming == nil ? project(atRow: row) : nil
        let cell = row >= 0 ? outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell : nil
        guard row >= 0, renaming == nil, let node = outline.item(atRow: row) as? Node,
            cell?.overAction(event.locationInWindow) != true
        else {
            card.hover(nil, rect: .zero, in: outline)
            return
        }
        card.hover(node.cardKind, rect: outline.rect(ofRow: row), in: outline)
    }
    override func mouseExited(with event: NSEvent) {
        card.hover(nil, rect: .zero, in: outline)
        glowing = nil
    }
    /// Opens a row's card at once, because a click asked for it.
    func openCard(_ node: Node) {
        let row = outline.row(forItem: node)
        if row >= 0 {
            card.open(node.cardKind, rect: outline.rect(ofRow: row), in: outline)
        }
    }
}
