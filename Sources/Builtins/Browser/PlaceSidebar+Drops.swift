// A link held over the browser's list: let go, it opens in a tab of its own, in the folder it is over if there is one.
import AppKit
import DesignKit
import KelpKit

extension PlaceSidebar {
    /// The web address that is dragged, if it is one.
    static func link(on board: NSPasteboard) -> String? {
        guard let url = NSURL(from: board) as URL?, ["http", "https"].contains(url.scheme?.lowercased()) else {
            return nil
        }
        return url.absoluteString
    }

    /// The folder at a point of the list. A live one takes nothing: it holds what it finds itself.
    private func folder(at point: NSPoint) -> String? {
        let layout = places
        return place.tabs.groups.first { folder in
            let inside = place.tabs.leads { $0.group == folder.id }.compactMap { layout.place(of: $0.id) }
            return folder.live == nil
                && inside.reduce(layout.place(of: folder.id) ?? .zero, NSUnionRect).contains(point)
        }?.id
    }

    /// Lights where the link would go: a folder's name, or New Tab.
    private func light(_ info: NSDraggingInfo?) -> Bool {
        let point = info.map { list.convert($0.draggingLocation, from: nil) }
        let over =
            info.map { Self.link(on: $0.draggingPasteboard) != nil } == true && !scroll.isHidden
            && point.map { scroll.frame.contains(convert($0, from: list)) } == true
        let folder = over ? point.flatMap(folder(at:)) : nil
        for (id, name) in names { name.restFill = id == folder ? .fillSelected : nil }
        newTab.restFill = over && folder == nil ? .fillSelected : nil
        return over
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard light(sender) else { return [] }
        return sender.draggingSourceOperationMask.contains(.copy) ? .copy : .link
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { _ = light(nil) }
    override func draggingEnded(_ sender: NSDraggingInfo) { _ = light(nil) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard light(sender), let link = Self.link(on: sender.draggingPasteboard) else { return false }
        let folder = folder(at: list.convert(sender.draggingLocation, from: nil))
        var tabs = place.tabs
        let id = tabs.open(link)
        if let folder { tabs.put(id, in: folder) }
        place.tabs = tabs
        return true
    }
}
