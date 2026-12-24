// The spaces some sites' links always open in.
import AppKit
import Core
import DesignKit
import KelpKit

extension BrowserPlace {
    /// The space an address goes to from a page, or from the tab in front: its site's own. nil when it stays: it has
    /// none, they are there already, the page is private, or it is on that site itself.
    func ruled(_ address: String, _ tab: BrowserTab? = nil) -> String? {
        guard let space = all.rule(for: address), all.kept.spaces.contains(where: { $0.id == space }) else {
            return nil
        }
        let from = tab.flatMap(id(of:)).flatMap(all.space(of:)).map { all.spaces[$0].id } ?? all.current
        if let tab, let url = URL(string: address), !Self.leaves(tab.uri, for: url) { return nil }
        let isPrivate = tab?.isPrivate ?? all.isPrivate
        return isPrivate || from == space ? nil : space
    }

    /// Goes to what the user typed over a page's address, in the site's space if it has one.
    func go(_ address: String, in tab: BrowserTab) {
        closeSuggestions()
        guard ruled(address, tab) != nil else {
            tab.load(address)
            tab.view.window?.makeFirstResponder(tab.web)
            return
        }
        view.window?.makeFirstResponder(nil)   // the field shows its page's address again
        let left = id(of: tab)
        follow(address, from: tab)
        guard let left, let space = all.space(of: left) else { return }
        // It was opened to get here.
        if all.spaces[space].tabs[left]?.address == PlaceTabs.blank { all.spaces[space].tabs.close(left) }
    }

    /// Opens what the user followed or typed in a tab of its own, in its site's space if that has one. Behind, a line
    /// says where it went.
    func follow(_ address: String, from tab: BrowserTab? = nil, inFront: Bool = true) {
        defer { if inFront { tab.map { comeForward(from: $0) } } }
        guard let space = ruled(address, tab) else {
            open(address, from: tab, inFront: inFront)
            return
        }
        open(address, in: space, inFront: inFront)
        guard let index = all.spaces.firstIndex(where: { $0.id == space }) else { return }
        all.spaces[index].tabs.closeBlank()   // what a new space has until something opens there
        if inFront { return }
        let name = all.spaces[index].name
        Banner.show(String(localized: "Opened in “\(name)”"))
    }

    /// The choice of a space for a page's site, once there are two.
    func addRule(to menu: NSMenu, for address: String) {
        guard !all.isPrivate, all.kept.spaces.count > 1, let site = AgentSites.site(of: address) else { return }
        let spaces = NSMenu(), now = all.rule(for: address)
        for space in all.kept.spaces {
            spaces.add(space.name, symbol: space.icon) { [weak self] in self?.all.rule(address, to: space.id) }
                .state = space.id == now ? .on : .off
        }
        spaces.addItem(.separator())
        spaces.add(String(localized: "Wherever I Am")) { [weak self] in self?.all.rule(address, to: nil) }
            .state = now == nil ? .on : .off
        menu.add(String(localized: "Always Open \(site) In"), submenu: spaces)
    }
}

extension PlaceSidebar {
    /// The sites whose links open in a space; choosing one takes it off the list.
    func sitesMenu(of space: String) -> NSMenu {
        let menu = NSMenu(), place = place
        for site in (place.all.rules ?? [:]).filter({ $0.value == space }).keys.sorted() {
            menu.add(site) { place.all.rule(site, to: nil) }.state = .on
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.add(String(localized: "Add Site…")) {
            Task {
                let typed = await prompt(String(localized: "Add Site"), "github.com")
                guard let typed = typed?.trimmingCharacters(in: .whitespaces), !typed.isEmpty else { return }
                guard AgentSites.site(of: typed) != nil else {
                    return Banner.show(String(localized: "“\(typed)” isn’t a site’s address."), style: .error)
                }
                place.all.rule(typed, to: space)
            }
        }
        return menu
    }
}
