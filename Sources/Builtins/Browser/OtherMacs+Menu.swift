// The other Macs' tabs as the user sees them: in the menu of closed tabs, in the command bar, and a space of theirs
// copied here.
import AppKit
import Core
import DesignKit
import KelpKit
import os

extension OtherMacs {
    /// The lists without the spaces that are locked on this Mac.
    private var shown: [MacTabs] {
        let all = BrowserPlace.current(app)?.all ?? BrowserPlace.kept(app)
        let locked = Set((all?.spaces ?? []).filter { $0.locks == true }.map(\.id))
        return macs.map { mac in
            var mac = mac
            mac.spaces.removeAll { locked.contains($0.id) }
            return mac
        }
    }
    /// The addresses there, for the command bar.
    var pages: [PlaceTabs.Page] { shown.flatMap(\.spaces).flatMap(\.tabs.pages) }

    /// Each Mac with its tabs, and its spaces to copy.
    func add(to menu: NSMenu, _ place: BrowserPlace) {
        for mac in shown {
            let there = NSMenu()
            there.autoenablesItems = false
            let ago = mac.at.formatted(.relative(presentation: .named))
            there.add(String(localized: "Updated \(ago)")) {}.isEnabled = false
            for space in mac.spaces where !space.tabs.pages.isEmpty {
                there.addItem(.sectionHeader(title: space.name))
                for page in space.tabs.pages.prefix(30) {
                    let item = there.add(page.called) { place.opens(page.address) }
                    item.toolTip = page.address
                    item.image = .symbol(page.stays ? "pin" : "globe")
                }
            }
            if !mac.spaces.isEmpty { there.addItem(.separator()) }
            for space in mac.spaces {
                if space.times != nil {
                    guard place.all.space(space.id)?.times == nil else { continue }   // it is the same already
                    there.add(String(localized: "Keep “\(space.name)” the Same Here")) { place.keepSame(space) }
                }
                there.add(String(localized: "Copy the Space “\(space.name)” Here")) { place.copy(space) }
            }
            menu.add(String(localized: "Tabs on \(mac.name)"), submenu: there)
        }
        if !macs.isEmpty { menu.addItem(.separator()) }
    }
}

extension BrowserPlace {
    /// Adds a copy of another Mac's space, with its pinned tabs and folders, and shows it. Its pages load as they are
    /// gone to.
    func copy(_ space: PlaceSpaces.Space) {
        guard let made = Logger.kelp("browser").attempt("copying a space", { try space.copied() }) else {
            return Banner.show(String(localized: "Couldn’t copy the space."), style: .error)
        }
        var all = all
        all.spaces.append(made)
        all.spaces[all.spaces.count - 1].tabs.tidy()
        all.current = made.id
        self.all = all
    }
}
