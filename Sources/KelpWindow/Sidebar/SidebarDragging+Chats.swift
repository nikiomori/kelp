// Dragging chats to another group of their project. The groups that can take them light up whole, the one under the
// pointer more, and the rest of the list goes faint.
import AppKit
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

/// The chats being dragged, and what lights up under the groups that take them.
@MainActor
final class ChatDrag {
    let chats: [String]
    /// By the group's id.
    var lights: [String: DropHint] = [:]
    init(_ chats: [String]) { self.chats = chats }
}

extension SidebarController {
    static let chatType = NSPasteboard.PasteboardType("dev.kelp.sidebar-chat")

    /// What a chat's row puts on the pasteboard: the chat, when a group could take it, and the row itself when it
    /// stands for its group, which it reorders. Nothing when neither. A parked chat stays in Parked.
    func chatWriter(_ node: Node, _ chat: String) -> NSPasteboardItem? {
        if case .parked? = (outline.parent(forItem: node) as? Node)?.kind { return nil }
        let item = NSPasteboardItem()
        if !WorkspaceActions(app).places(for: chat).isEmpty { item.setString(chat, forType: Self.chatType) }
        if node.aloneIn != nil, node.under == nil { item.setString(node.key, forType: Self.rowType) }
        return item.types.isEmpty ? nil : item
    }

    /// Whether the pointer is on the middle half of a row, where a dragged chat that is alone in its group joins the
    /// group under it; nearer an edge, its row goes between the others.
    func inMiddle(_ info: NSDraggingInfo) -> Bool {
        let point = outline.convert(info.draggingLocation, from: nil), row = outline.row(at: point)
        guard row >= 0 else { return false }
        let rect = outline.rect(ofRow: row)
        return rect.insetBy(dx: 0, dy: rect.height / 4).contains(point)
    }

    /// The group the row is in: the group's own row, or for rows right under a project its own screen.
    private func group(of node: Node?) -> String? {
        var up = node
        while let row = up {
            if case .workspace(let id) = row.kind { return id }
            if let id = row.aloneIn { return id }
            if case .project = row.kind { return row.workspace }
            up = outline.parent(forItem: row) as? Node
        }
        return nil
    }

    /// Whether every one of `chats` is in the group or can go there, and one isn't there yet.
    private func takes(_ chats: [String], _ group: String) -> Bool {
        let coming = chats.filter { app.session($0)?.worktreeId != group }
        return !coming.isEmpty
            && coming.allSatisfy { WorkspaceActions(app).places(for: $0).contains { $0.id == group } }
    }

    /// The chats a drag brings and the group under the pointer that takes them.
    func chatDrop(_ info: NSDraggingInfo) -> (chats: [String], group: String)? {
        let items = info.draggingPasteboard.pasteboardItems ?? []
        let chats = items.compactMap { $0.string(forType: Self.chatType) }
        guard info.draggingSource as? NSOutlineView === outline, !chats.isEmpty, chats.count == items.count else {
            return nil
        }
        let row = outline.row(at: outline.convert(info.draggingLocation, from: nil))
        guard let id = group(of: outline.item(atRow: row) as? Node), takes(chats, id) else { return nil }
        return (chats, id)
    }

    func chatsLifted(_ items: [Any]) {
        let chats = items.compactMap { item -> String? in
            if case .agent(let id)? = (item as? Node)?.kind { id } else { nil }
        }
        guard !chats.isEmpty, chats.count == items.count,
            chats.contains(where: { !WorkspaceActions(app).places(for: $0).isEmpty })
        else { return }
        chatDrag = ChatDrag(chats)
        lightGroups(over: nil)
    }
    func chatsDropped() {
        guard let drag = chatDrag else { return }
        chatDrag = nil
        drag.lights.values.forEach { $0.hide() }
        outline.enumerateAvailableRowViews { view, row in self.dim(view, row) }
    }

    /// Lights the groups that take what is dragged, `over` more. Called on each move of the pointer, so the lights
    /// stay under their rows when the list changes meanwhile.
    func lightGroups(over: String?) {
        guard let drag = chatDrag else { return }
        for group in Set(app.openWorkspaces.map(\.id)).union(drag.lights.keys) {
            guard takes(drag.chats, group), let node = workspaceNode(group), let place = block(node) else {
                drag.lights.removeValue(forKey: group)?.hide()
                continue
            }
            let light = drag.lights[group] ?? DropHint()
            if light.superview == nil { outline.addSubview(light) }
            light.layer?.cornerRadius = SidebarRowView.pillRadius(inCard: cardInset(node) != nil)
            light.show(place, as: group == over ? .over : .wash)
            drag.lights[group] = light
        }
        outline.enumerateAvailableRowViews { view, row in self.dim(view, row) }
    }

    /// Makes a row faint while chats are dragged that its group can't take, and the dragged rows themselves.
    func dim(_ view: NSTableRowView, _ row: Int) {
        guard let view = view as? SidebarRowView else { return }
        guard let chats = chatDrag?.chats else { return view.faint = nil }
        let node = outline.item(atRow: row) as? Node
        if case .agent(let id)? = node?.kind, chats.contains(id) { return view.faint = true }
        guard let group = group(of: node) else { return view.faint = false }
        view.faint = !takes(chats, group) && !chats.contains { app.session($0)?.worktreeId == group }
    }

    /// Where a group's rows are, its own first, as one shape in line with the rows' pills. nil while it has no row.
    private func block(_ node: Node) -> NSRect? {
        let first = outline.row(forItem: node), last = outline.row(forItem: lastRow(node))
        guard first >= 0, last >= first else { return nil }
        let end = outline.rect(ofRow: last)
        var place = SidebarRowView.pill(
            in: outline.rect(ofRow: first), pads: pads(node), card: cardInset(node), content: rest(node))
        place.size.height = max(place.height, end.maxY - pads(lastRow(node)).bottom - 1 - place.minY)
        return place
    }
}

extension SidebarCell {
    /// A chat under the pointer is its logo, name and helpers' dots on a small plate, not the whole row.
    override var draggingImageComponents: [NSDraggingImageComponent] {
        guard case .agent = node.kind else { return super.draggingImageComponents }
        let name = convert(title.bounds, from: title)
        var end = min(name.maxX, name.minX + title.intrinsicContentSize.width)   // the label fills the row
        if family.superview != nil, !family.isHidden { end = convert(family.bounds, from: family).maxX }
        let shown = NSRect(x: 0, y: 0, width: end + Metrics.gap, height: bounds.height), row = snapshot()
        let plate = NSImage(size: shown.size)
        // Drawn now, in the row's appearance: the drag's own window has the system's.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            plate.lockFocus()
            defer { plate.unlockFocus() }
            let rect = NSRect(origin: .zero, size: shown.size)
            let shape = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: Metrics.radiusSM, yRadius: Metrics.radiusSM)
            ink.bg.setFill()
            shape.fill()
            NSColor.separatorColor.setStroke()
            shape.stroke()
            row.draw(in: rect, from: rect, operation: .sourceOver, fraction: 1)
        }
        let part = NSDraggingImageComponent(key: .icon)
        part.contents = plate
        part.frame = shown
        return [part]
    }
}
