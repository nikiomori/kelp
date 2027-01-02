// Tabs dropped between tabs: where the insertion mark goes and which index a drop lands at. Files held over a tab.
import AppKit
import Core
import DesignKit

extension NSPasteboard.PasteboardType {
    @_spi(Window) public static let kelpTab = NSPasteboard.PasteboardType("dev.kelp.tab")
}

extension TabStrip {
    // MARK: drops between tabs
    /// The gap a drop of `tab` lands in. A tab of this strip takes the place of the one it is held over, wherever on
    /// that one the pointer is: past it going right, before it going left. A tab from another pane goes to the nearer
    /// side.
    private func index(of tab: String, at point: NSPoint) -> Int {
        let pointX = stack.convert(point, from: nil).x
        guard let from = buttons.firstIndex(where: { $0.item?.id == tab }) else {
            return buttons.firstIndex { $0.frame.midX > pointX } ?? buttons.count
        }
        if pointX > buttons[from].frame.maxX { return (buttons.lastIndex { $0.frame.minX <= pointX } ?? from) + 1 }
        return min(buttons.firstIndex { $0.frame.maxX >= pointX } ?? from, from)
    }
    private func showInsertion(_ position: Int) {
        let local = position < buttons.count ? buttons[position].frame.minX - 1 : (buttons.last?.frame.maxX ?? 6)
        let markX = convert(NSPoint(x: local, y: 0), from: stack).x
        let frame = NSRect(x: markX, y: 4, width: 2, height: bounds.height - 8)
        if insertion.isHidden {   // it comes in where it's needed, then glides from gap to gap
            insertion.frame = frame
            // Coloured as it shows, so it has the theme's accent and the appearance as they are now.
            effectiveAppearance.performAsCurrentDrawingAppearance {
                insertion.layer?.backgroundColor = NSColor.themeAccent.cgColor
            }
            insertion.isHidden = false
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.duration(Motion.fast)
                insertion.animator().frame = frame
            }
        }
    }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let id = sender.draggingPasteboard.string(forType: .kelpTab) else { return [] }
        showInsertion(index(of: id, at: sender.draggingLocation))
        return .move
    }
    public override func draggingExited(_ sender: NSDraggingInfo?) { insertion.isHidden = true }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        insertion.isHidden = true
        guard let id = sender.draggingPasteboard.string(forType: .kelpTab) else { return false }
        onDropTab?(id, index(of: id, at: sender.draggingLocation))
        return true
    }
}

/// A page's tab held over a chat's brings the chat forward, as a file does (below), to be dropped on its pane.
extension TabStrip: NSSpringLoadingDestination {
    private func springTab(_ drag: NSDraggingInfo) -> String? {
        let point = stack.convert(drag.draggingLocation, from: nil)
        guard let button = buttons.first(where: { $0.frame.contains(point) }), !button.selected,
            let id = button.item?.id, springs?(id, drag.draggingPasteboard) == true
        else { return nil }
        return id
    }
    public func springLoadingEntered(_ draggingInfo: NSDraggingInfo) -> NSSpringLoadingOptions {
        springLoadingUpdated(draggingInfo)
    }
    public func springLoadingUpdated(_ draggingInfo: NSDraggingInfo) -> NSSpringLoadingOptions {
        let tab = springTab(draggingInfo)
        if tab != springing {   // each tab waits its own moment
            springing = tab
            draggingInfo.resetSpringLoading()
        }
        return tab == nil ? .disabled : .enabled
    }
    public func springLoadingActivated(_ activated: Bool, draggingInfo: NSDraggingInfo) {
        if activated, let tab = springTab(draggingInfo) { onSelect?(tab) }
    }
    public func springLoadingHighlightChanged(_ draggingInfo: NSDraggingInfo) {}   // the insertion mark shows; no blink
    public func springLoadingExited(_ draggingInfo: NSDraggingInfo) { springing = nil }
}

/// A file held over a tab brings it forward, as Finder's folders spring open: macOS's own spring-loading, its delay as
/// the Mac is set, a Force Touch at once. Dropped on the tab in front, the file lands as on its pane (an agent types
/// the path); on another tab, as on the group, where it opens (`GroupView.drop`).
extension TabButton: NSSpringLoadingDestination {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if dropHint.superview !== self { addSubview(dropHint) }
        dropHint.layer?.cornerRadius = layer?.cornerRadius ?? Metrics.radiusSM   // the tab's capsule
        dropHint.show(bounds)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropHint.hide() }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropHint.hide() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHint.hide()
        return strip?.onDropFile?(sender, selected) ?? false
    }

    func springLoadingEntered(_ draggingInfo: NSDraggingInfo) -> NSSpringLoadingOptions {
        selected ? .disabled : .enabled
    }
    func springLoadingActivated(_ activated: Bool, draggingInfo: NSDraggingInfo) {
        if activated, let id = item?.id { strip?.onSelect?(id) }
    }
    /// The tab shows the drop's look all the while a file is over it, so the system's blink before it opens isn't
    /// drawn: it would be a flicker.
    func springLoadingHighlightChanged(_ draggingInfo: NSDraggingInfo) {}
}
