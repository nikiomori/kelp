// Several tabs picked in the list, with ⌘ one by one or with ⇧ all up to one, to be moved or closed together.
import AppKit
import Core
import DesignKit
import KelpKit

extension BrowserPlace {
    /// Adds a tab to the picked ones or takes it from them, or picks all from the tab in front to it. The empty tab is
    /// New Tab in the list, and is none of them.
    func pick(_ id: String, range: Bool) {
        guard let front = tabs.front else { return }
        let new = tabs.new?.id
        guard front != new else { return tabs.front = id }
        let rows = tabs.shown.map(\.id).filter { tabs.unit($0)[0] == $0 && $0 != new }
        let id = tabs.unit(id)[0], from = tabs.unit(front)[0]
        if range, let one = rows.firstIndex(of: from), let other = rows.firstIndex(of: id) {
            picked = Set(rows[min(one, other)...max(one, other)])
        } else if picked.remove(id) == nil {
            picked.formUnion([from, id])
        } else if id == from {
            tabs.front = tabs.pages.first { picked.contains($0.id) }?.id ?? front
        }
        tidyPicks()
    }
    /// A click on a tab, in the list or on its site's icon: its page takes the page's place, beside the chats or in the
    /// whole window. With ⌥ (`beside`) it comes beside what is in sight. Nothing is picked any more.
    func choose(_ id: String, beside: Bool = false) {
        if beside { putBeside(id) } else { come(id, in: app.workbench.sight == .both ? .both : .web) }
    }
    /// Brings a tab in front with the keys in its page. Without a `sight`, what stands beside it stays. One of those
    /// that stood together with a page alone in the window is alone in its turn.
    func come(_ id: String, in sight: Sight? = nil) {
        picked = []
        show(id)
        let isAlone = room.isZoomed && app.workbench.sight == .web
        if let sight, !isAlone { app.workbench.see(sight) }
        app.workbench.showWeb()
    }
    /// A tab that goes, or out of sight in a folded folder, is no longer picked, and none is once a tab that isn't one
    /// comes in front.
    func tidyPicks() {
        guard !picked.isEmpty else { return }
        let shown = tabs.shown.map(\.id), left = picked.filter { shown.contains($0) && tabs.unit($0)[0] == $0 }
        let isLit = tabs.front.map { left.contains(tabs.unit($0)[0]) } == true
        picked = isLit && left.count > 1 ? left : []
    }

    /// What is done to a tab is done to: all that are picked, when it's one of them, in the list's order.
    func together(_ id: String) -> [String] {
        picked.contains(tabs.unit(id)[0]) ? tabs.pages.map(\.id).filter(picked.contains) : [id]
    }
    /// The same with each half of those side by side.
    func whole(_ ids: [String]) -> [String] { ids.count > 1 ? ids.flatMap(tabs.unit) : ids }

    func togglePin(_ id: String) { togglePin(together(id)) }
    func togglePin(_ ids: [String]) {
        let loose = ids.filter { tabs[$0]?.isKept != true }
        tabs.move(loose.isEmpty ? ids : loose, to: loose.isEmpty ? .loose(0) : .shelf(PlaceTabs.Spot.last))
    }
}

extension PlaceSidebar {
    /// A tab is pressed. With ⌥ it goes beside what is in sight. One of several picked waits for the click, as a drag
    /// moves them all, and so does one that takes the window from the chats.
    func press(_ id: String, _ keys: NSEvent.ModifierFlags) {
        pressedOver = place.tabs.front
        if keys.contains(.option) {
            place.putBeside(id)
        } else if !keys.isDisjoint(with: [.command, .shift]) {
            place.pick(id, range: keys.contains(.shift))
        } else if place.together(id).count == 1, place.app.workbench.sight == .web {
            place.choose(id)
        }
    }

    func menu(ofPicked ids: [String]) -> NSMenu {
        let menu = NSMenu(), place = place, all = place.whole(ids), pages = all.compactMap { place.tabs[$0] }
        menu.autoenablesItems = false
        func canPin(_ id: String) -> Bool { place.tabs.takes(id, at: .shelf(0)) }
        let kept = pages.allSatisfy(\.isKept)
        menu.add(kept ? String(localized: "Unpin Tabs") : String(localized: "Pin Tabs")) { place.togglePin(ids) }
            .isEnabled = kept || ids.contains { place.tabs[$0]?.isKept == false && canPin($0) }
        if !pages.allSatisfy(\.tile) {
            menu.add(String(localized: "Pin as Icons")) { place.tabs.move(ids, to: .tile(PlaceTabs.Spot.last)) }
                .isEnabled = ids.contains { place.tabs[$0]?.tile == false && canPin($0) }
        }
        addMoves(to: menu, ids)
        if ids.count == all.count, all.count <= PlaceTabs.Split.most, let first = all.first {
            menu.add(String(localized: "Open in Split View")) { place.split(first, with: Array(all.dropFirst())) }
        }
        let addresses = pages.map(\.address).filter { !$0.hasPrefix(PlaceTabs.blank) }
        menu.add(String(localized: "Copy Addresses")) {
            BrowserTab.copy(addresses.joined(separator: "\n"))
        }.isEnabled = !addresses.isEmpty
        menu.addItem(.separator())
        let awake = all.filter { place.ending($0) == .sleep }, gone = pages.filter { !place.isPull($0) }.map(\.id)
        if !awake.isEmpty { menu.add(String(localized: "Put to Sleep")) { place.end(awake) } }
        if !gone.isEmpty { menu.add(String(localized: "Close \(gone.count) Tabs")) { place.close(gone) } }
        return menu
    }

    /// Into a folder, or another space.
    func addMoves(to menu: NSMenu, _ ids: [String]) {
        let place = place, groups = NSMenu(), pages = ids.compactMap { place.tabs[$0] }
        groups.add(String(localized: "New Folder")) { [weak self] in self?.newFolder(with: ids) }
        for group in place.tabs.groups where group.live == nil && !pages.allSatisfy({ $0.group == group.id }) {
            groups.add(group.name) { place.tabs.move(ids, to: .folder(group.id, PlaceTabs.Spot.last)) }
        }
        menu.add(String(localized: "Move to Folder"), submenu: groups)
        if ids.count == 1, let page = pages.first, page.group != nil, page.project == nil {
            menu.add(String(localized: "Remove from Folder")) { place.tabs.put(page.id, in: nil) }
        }
        addSpaces(to: menu) { spaces, space in for id in ids { spaces.send(id, to: space) } }
    }
    func addSpaces(to menu: NSMenu, _ send: @escaping (inout PlaceSpaces, _ to: String) -> Void) {
        let place = place, spaces = NSMenu()
        guard !place.all.isPrivate, place.all.kept.spaces.count > 1 else { return }
        for space in place.all.kept.spaces where space.id != place.all.current {
            spaces.add(space.name) {
                var all = place.all   // in one change: no tab that goes comes in front on the way
                send(&all, space.id)
                place.all = all
            }
        }
        menu.add(String(localized: "Move to Space"), submenu: spaces)
    }
}
