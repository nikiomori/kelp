// A tab or a folder dragged on the browser's side. A copy of its row goes with the pointer, over the page too, and its
// place in the list stays open where it would stand. Over the page, the half it would take is lit.
import AppKit
import DesignKit
import KelpKit

extension PlaceSidebar {
    /// What is dragged. The row itself stays in the list, unseen: it gets the mouse's events.
    struct Lift {
        let id: String
        /// Where on it the pointer holds it.
        let grip: NSPoint
        /// Its row again, on a card: two tabs side by side on their plate, or a tab, or a folder's name.
        let card: FloatingCard, parts: [NSView]
        /// The tab whose page it is over.
        var over: String?
    }

    func drag(_ id: String, _ event: NSEvent, ended: Bool) {
        let at = list.convert(event.locationInWindow, from: nil)
        if lift == nil {
            guard !ended, let place = places.place(of: id), let from = (names[id] ?? tabs[id])?.pressedAt else {
                return
            }
            let press = list.convert(from, from: nil)
            lift = lifted(id, grip: NSPoint(x: press.x - place.minX, y: press.y - place.minY))
            update()   // its place opens
        }
        guard let grip = lift?.grip else { return }
        let right = half(under: event)
        place.pages.light(ended ? nil : right)
        if ended { return drop(id, right) }
        if right == nil {
            list.autoscroll(with: event)
            let layout = places, high = layout.place(of: id)?.height ?? 0
            var tabs = place.tabs
            tabs.move(id, to: layout.spot(at: NSPoint(x: at.x, y: at.y - min(grip.y, high) + high / 2)))
            if tabs != place.tabs {
                place.tabs = tabs
                update()
            }
        }
        follow(at)
    }

    private func lifted(_ id: String, grip: NSPoint) -> Lift {
        let unit = place.tabs.unit(id)
        var parts: [NSView] = place.tabs.group(id) == nil ? unit.map { _ in PlaceTab() } : [GroupName()]
        if unit.count > 1 { parts.insert(pairPlate(), at: 0) }
        let held = FlippedView(), card = FloatingCard(held, radius: Metrics.radiusMD)
        parts.forEach(held.addSubview)
        addSubview(card)
        return Lift(id: id, grip: grip, card: card, parts: parts)
    }

    /// Shows on the copy what the rows show.
    func showLifted() {
        guard let lift else { return }
        for (id, tab) in zip(place.tabs.unit(lift.id), lift.parts.compactMap { $0 as? PlaceTab }) {
            if let page = place.tabs[id] { show(page, on: tab) }
        }
        if let folder = place.tabs.group(lift.id) { (lift.parts.first as? GroupName).map { show(folder, on: $0) } }
    }

    /// Puts the copy under the pointer, as wide as its place in the list is now: a tile is narrower than a row.
    private func follow(_ at: NSPoint) {
        guard let lift, let place = places.place(of: lift.id) else { return }
        let grip = NSPoint(
            x: lift.grip.x < place.width ? lift.grip.x : place.width / 2, y: min(lift.grip.y, place.height))
        lift.card.frame = NSRect(
            origin: convert(NSPoint(x: at.x - grip.x, y: at.y - grip.y), from: list), size: place.size)
        let whole = NSRect(origin: .zero, size: place.size)
        let frames = lift.parts.count > 1 ? [whole] + PlaceLayout.halves(of: whole) : [whole]
        for (part, frame) in zip(lift.parts, frames) { part.frame = frame }
    }

    private func drop(_ id: String, _ right: Bool?) {
        guard let gone = lift else { return }
        lift = nil
        gone.card.removeFromSuperview()
        // The row goes to its place from where it was let go.
        let rows = [names[id]].compactMap { $0 } + place.tabs.unit(id).compactMap { tabs[$0] }
        for (row, part) in zip(rows, gone.parts.filter { $0 is PlaceRow }) {
            row.frame = list.convert(part.convert(part.bounds, to: self), from: self)
        }
        if let right, let over = gone.over {
            place.split(over, with: id, right: right)
        } else if place.tabs[id] != nil, place.tabs.front.map(place.tabs.unit)?.contains(id) != true {
            place.tabs.front = id
        }
        update()
    }

    /// Whether what is dragged would take the page's right half, or its left; nil when it isn't over the page. What it
    /// would stand beside comes in front there: the page before, or the one seen last when the tab in front is dragged.
    private func half(under event: NSEvent) -> Bool? {
        let at = place.pages.convert(event.locationInWindow, from: nil)
        guard let lift, let tab = place.tabs[lift.id], !peeking, place.tabs.unit(tab.id).count == 1,
            place.pages.bounds.contains(at)
        else { return nil }
        let other = lift.over ?? (pressedOver == tab.id ? place.tabs.seenLast(but: tab.id) : pressedOver)
        guard let other, place.tabs[other] != nil else { return nil }
        self.lift?.over = other
        if place.tabs.front != other { place.tabs.front = other }
        return place.pages.isRight(at.x)
    }
}
