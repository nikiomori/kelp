// A tab or a folder dragged in the browser's list. A copy of its row goes with the pointer, over the page too, and its
// place in the list stays open where it would stand. Over the page, the part it would take is lit.
import AppKit
import DesignKit
import KelpKit

extension PlaceSidebar {
    /// What is dragged. The row itself stays in the list, unseen: it gets the mouse's events.
    struct Lift {
        let id: String
        /// All that is dragged, in the list's order, and those of them that have no place on the way.
        let ids: [String], others: Set<String>
        /// Where on it the pointer holds it.
        let grip: NSPoint
        /// Its row again, on a card: two tabs side by side on their plate, or a tab, or a folder's name.
        let card: FloatingCard, parts: [NSView]
        /// Where it would go in the list, or nil: it stays where it is.
        var spot: PlaceTabs.Spot?
        /// The tab whose page it is over, or that of one beside it.
        var over: String?
        /// Whether it was at the top of the list. Until then nothing there makes room, so no row moves under the hand
        /// as the drag begins.
        var wasAtTop = false
    }

    func drag(_ id: String, _ event: NSEvent, ended: Bool) {
        let at = list.convert(event.locationInWindow, from: nil)
        if lift?.id != id {
            endDrag()
            guard !ended, let place = places.place(of: id), let from = (names[id] ?? tabs[id])?.pressedAt else {
                return
            }
            let press = list.convert(from, from: nil)
            lift = lifted(id, grip: NSPoint(x: press.x - place.minX, y: press.y - place.minY))
            update()   // its place opens
        }
        guard let grip = lift?.grip else { return }
        if !ended, give(id, event) { return }
        let drop = drop(under: event), was = (lift?.spot, lift?.wasAtTop)
        if drop != nil { lift?.spot = nil }   // over the page, the list is as it was
        if ended { return self.drop(id, drop) }
        place.pages.light(drop)
        if drop == nil {
            list.autoscroll(with: event)
            let layout = places, high = layout.place(of: id)?.height ?? 0
            let middle = NSPoint(x: at.x, y: at.y - min(grip.y, high) + high / 2)
            if layout.isTop(middle) { lift?.wasAtTop = true }
            let spot = places.spot(at: middle)
            if place.tabs.takes(id, at: spot) { lift?.spot = spot }
        }
        if was != (lift?.spot, lift?.wasAtTop) { update() }
        follow(at)
    }

    /// Over the chats a tab goes on as a gift to them, which they light up for. The tabs are as they were then.
    private func give(_ id: String, _ event: NSEvent) -> Bool {
        let pages = place.half.window === window && place.app.workbench.inPlace ? place.half : self
        let at = event.locationInWindow
        guard let lift, lift.others.isEmpty, place.tabs.unit(id) == [id], place.canGive(id),
            window?.contentView?.frame.contains(at) == true, at.x < pages.convert(pages.bounds, to: nil).minX
        else { return false }
        let picture = NSImage(size: lift.card.bounds.size)
        if let drawn = lift.card.bitmapImageRepForCachingDisplay(in: lift.card.bounds) {
            lift.card.cacheDisplay(in: lift.card.bounds, to: drawn)
            picture.addRepresentation(drawn)
        }
        endDrag()
        if let front = pressedOver, place.tabs[front] != nil { place.tabs.front = front }
        update()
        place.app.workbench.drag(PageGift(place, id), picture: picture, from: list, with: event) {}
        return true
    }

    /// Nothing is dragged any more: it was let go, or it's gone.
    func endDrag() {
        lift?.card.removeFromSuperview()
        lift = nil
        place.pages.light(nil)
    }

    private func lifted(_ id: String, grip: NSPoint) -> Lift {
        let unit = place.tabs.unit(id)
        var parts: [NSView] = place.tabs.group(id) == nil ? unit.map { _ in PlaceTab() } : [GroupName()]
        if unit.count > 1 { parts.insert(pairPlate(), at: 0) }
        let held = FlippedView(), card = FloatingCard(held, radius: Metrics.radiusMD)
        parts.forEach(held.addSubview)
        window?.contentView?.addSubview(card)   // the page is beside the panel
        let ids = place.together(id)
        if ids.count > 1 {
            let count = CountCapsule(.badge)
            count.text = CountCapsule.text(ids.flatMap(place.tabs.unit).count)
            held.addSubview(count)
            parts.append(count)
        }
        return Lift(id: id, ids: ids, others: Set(ids).subtracting(unit + [id]), grip: grip, card: card, parts: parts)
    }

    /// Shows on the copy what the rows show.
    func showLifted() {
        guard let lift else { return }
        let listed = listed   // over the tiles it is a tile already
        for (id, tab) in zip(listed.unit(lift.id), lift.parts.compactMap { $0 as? PlaceTab }) {
            if let page = listed[id] { show(page, on: tab) }
        }
        if let folder = place.tabs.group(lift.id) { (lift.parts.first as? GroupName).map { show(folder, on: $0) } }
    }

    /// Puts the copy under the pointer, as wide as its place in the list is now: a tile is narrower than a row.
    private func follow(_ at: NSPoint) {
        guard let lift, let place = places.place(of: lift.id) else { return }
        let grip = NSPoint(
            x: lift.grip.x < place.width ? lift.grip.x : place.width / 2, y: min(lift.grip.y, place.height))
        let there = NSRect(origin: NSPoint(x: at.x - grip.x, y: at.y - grip.y), size: place.size)
        lift.card.frame = lift.card.superview?.convert(there, from: list) ?? there
        let whole = NSRect(origin: .zero, size: place.size)
        let rows = lift.parts.filter { !($0 is CountCapsule) }
        let frames = rows.count > 1 ? [whole] + PlaceLayout.parts(rows.count - 1, of: whole) : [whole]
        for (part, frame) in zip(rows, frames) { part.frame = frame }
        if let count = lift.parts.last as? CountCapsule {
            let size = count.fittingSize
            count.frame = NSRect(
                x: whole.maxX - size.width - Metrics.gap, y: (whole.height - size.height) / 2, width: size.width,
                height: size.height)
        }
    }

    private func drop(_ id: String, _ drop: PlacePane.Drop?) {
        guard let gone = lift else { return }
        var tabs = listed
        // The row goes to its place from where it was let go.
        let rows = [names[id]].compactMap { $0 } + tabs.unit(id).compactMap { self.tabs[$0] }
        for (row, part) in zip(rows, gone.parts.filter { $0 is PlaceRow }) {
            row.frame = list.convert(part.bounds, from: part)
        }
        endDrag()
        if let drop, let over = gone.over {
            place.drop(id, drop, on: tabs.unit(over)[drop.page])
        } else {
            if gone.others.isEmpty, tabs[id] != nil, tabs.front.map(tabs.unit)?.contains(id) != true { tabs.front = id }
            if tabs != place.tabs { place.tabs = tabs }
        }
        update()
    }

    /// Where on the page what is dragged would go; nil when it isn't over the page. What it would stand beside comes in
    /// front there: the page before, or the one seen last when the tab in front is dragged.
    private func drop(under event: NSEvent) -> PlacePane.Drop? {
        let at = place.pages.convert(event.locationInWindow, from: nil)
        guard let lift, let tab = place.tabs[lift.id], place.pages.window === window,
            place.tabs.unit(tab.id).count == 1, lift.others.isEmpty,
            place.pages.bounds.contains(at),
            !bounds.contains(convert(event.locationInWindow, from: nil))   // the list may lie over the page
        else { return nil }
        let other = lift.over ?? (pressedOver == tab.id ? place.tabs.seenLast(but: [tab.id]) : pressedOver)
        guard let other, place.tabs[other] != nil else { return nil }
        self.lift?.over = other
        if place.tabs.front != other { place.tabs.front = other }
        return place.pages.drop(at: at)
    }
}
