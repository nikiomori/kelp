// The right-click menus of the browser's list: a tab's, and a folder's with its name and colour.
import AppKit
import Core
import DesignKit
import KelpKit

extension PlaceSidebar {
    func menu(for id: String) -> NSMenu? {
        guard let page = place.tabs[id] else { return nil }
        let picked = place.together(id)
        if picked.count > 1 { return menu(ofPicked: picked) }
        let menu = NSMenu(), place = place
        menu.autoenablesItems = false
        addPins(to: menu, page)
        addMoves(to: menu, [id])
        place.addRule(to: menu, for: page.address)
        if place.tabs.split(id) != nil {
            place.addSplit(to: menu, id)
        } else if let front = place.tabs.front, front != id {
            menu.add(String(localized: "Open in Split View")) { place.split(front, with: id) }
        }
        place.addGive(to: menu, id)
        menu.addItem(.separator())
        if isSeen, row(id)?.bare == false {   // its name is typed in the list
            menu.add(String(localized: "Rename Tab")) { [weak self] in self?.rename(tab: id) }
        }
        let isBlank = page.address.hasPrefix(PlaceTabs.blank)
        menu.add(String(localized: "Reload Tab")) { place.live[id]?.reloadPage() }.isEnabled =
            place.live[id] != nil && !isBlank
        menu.add(String(localized: "Copy Address")) { BrowserTab.copy(page.address) }.isEnabled = !isBlank
        menu.add(String(localized: "Duplicate Tab")) { place.tabs.open(page.address, from: id) }
        if let tab = place.live[id], tab.pageWatch.state == .watching { tab.addWatch(to: menu) }
        if let tab = place.live[id], let sound = tab.sound { menu.add(sound.action) { tab.toggleSound() } }
        menu.addItem(.separator())
        if place.ending(id) == .sleep { menu.add(String(localized: "Put to Sleep")) { place.finish(id) } }
        if !place.isPull(page) { menu.add(String(localized: "Close Tab")) { place.close(id) } }
        let kept = place.tabs.unit(id),
            others = place.tabs.pages.filter { !kept.contains($0.id) && !$0.stays }.map(\.id)
        if let at = place.tabs.index(kept.last), page.loose {
            let below = place.tabs.pages[(at + 1)...].map(\.id)
            menu.add(String(localized: "Close Tabs Below")) { place.close(below) }.isEnabled = !below.isEmpty
        }
        menu.add(String(localized: "Close Other Tabs")) { place.close(others) }.isEnabled =
            !others.isEmpty
        return menu
    }

    /// How it is pinned, and for a pinned tab that went on from its page, the way back there or to stay here.
    private func addPins(to menu: NSMenu, _ page: PlaceTabs.Page) {
        let place = place, id = page.id, canPin = place.tabs.takes(id, at: .shelf(0))
        menu.add(page.isKept ? String(localized: "Unpin Tab") : String(localized: "Pin Tab")) { place.togglePin(id) }
            .isEnabled = canPin
        menu.add(page.tile ? String(localized: "Pin as Row") : String(localized: "Pin as Icon")) {
            place.tabs.pin(id, tile: !page.tile)
        }.isEnabled = canPin
        if page.isAway {
            menu.add(String(localized: "Back to the Pinned Page")) { place.goHome(id) }
            menu.add(String(localized: "Pin This Page Instead")) { place.tabs.pinHere(id) }
        }
    }

    func menu(of id: String) -> NSMenu? {
        guard let group = place.tabs.group(id) else { return nil }
        let menu = NSMenu(), place = place
        menu.add(String(localized: "Rename Folder")) { [weak self] in self?.rename(folder: id) }
        let colors = NSMenu()
        colors.add(String(localized: "None")) { place.tabs.change(group: id) { $0.tint = nil } }
            .state = group.tint == nil ? .on : .off
        for (index, color) in Self.colors.enumerated() {
            colors.add(color.name) { place.tabs.change(group: id) { $0.tint = index } }
                .state = index == group.tint ? .on : .off
        }
        menu.add(String(localized: "Color"), submenu: colors)
        place.addProjects(to: menu, of: group)
        addSpaces(to: menu) { $0.send(folder: id, to: $1) }
        if let feed = group.live?.feed { place.feeds.add(to: menu, id, feed) } else { menu.addItem(.separator()) }
        if place.ending(folder: id) == .sleep {
            menu.add(String(localized: "Put Its Tabs to Sleep")) { place.finishFolder(id) }
        }
        menu.add(String(localized: "Remove Folder, Keep Tabs")) { place.tabs.ungroup(id) }
        menu.add(String(localized: "Close Folder")) { place.closeFolder(id) }
        return menu
    }

    /// The folders that fill themselves with one kind of thing: the user's own, or a project's.
    private func liveMenu(_ mine: String, _ name: String, _ all: PlaceTabs.Live) -> NSMenu {
        let menu = NSMenu(), place = place
        menu.autoenablesItems = false
        func add(_ title: String, _ name: String, _ source: PlaceTabs.Live) {
            menu.add(title) { place.tabs.makeLive(name, from: source) }
                .isEnabled = !place.tabs.groups.contains { $0.live == source }
        }
        add(mine, name, all)
        if !place.app.repos.isEmpty { menu.addItem(.separator()) }
        for repo in place.app.repos { add(repo.name, repo.name, .init(project: repo.id, issues: all.issues)) }
        return menu
    }

    /// The plus at the panel's foot: a folder, one that fills itself, or a space.
    func addMenu() -> NSMenu {
        let menu = NSMenu(), place = place
        menu.add(String(localized: "New Folder")) { [weak self] in self?.newFolder() }
        menu.add(
            String(localized: "New Folder of Open Pull Requests"),
            submenu: liveMenu(
                String(localized: "Mine, in All Projects"), String(localized: "My Pull Requests"), .init())
        )
        menu.add(
            String(localized: "New Folder of Open Issues"),
            submenu: liveMenu(
                String(localized: "Assigned to Me, in All Projects"), String(localized: "My Issues"),
                .init(issues: true)))
        if !place.all.isPrivate {
            menu.add(String(localized: "New Folder of a Site’s News…")) {
                let title = String(localized: "New Folder of a Site’s News")
                Self.ask(title, about: String(localized: "The site’s address, or that of its RSS feed.")) { address in
                    Task { await place.feeds.add(address) }
                }
            }
        }
        menu.addItem(.separator())
        menu.add(String(localized: "New Space…")) { Self.ask(String(localized: "New Space")) { place.all.add($0) } }
        return menu
    }

    func newTabMenu() -> NSMenu {
        let menu = NSMenu(), place = place
        menu.autoenablesItems = false
        menu.add(String(localized: "New Tab")) { place.newTab() }
        menu.add(String(localized: "New Private Tab")) { place.newPrivateTab() }
        menu.addItem(.separator())
        menu.add(String(localized: "Reopen Closed Tab")) { place.reopen() }.isEnabled = !place.tabs.closedLast
            .isEmpty
        return menu
    }

    /// The tabs and folders closed last, newest first, and when unused ones close by themselves.
    func closedMenu() -> NSMenu {
        let menu = NSMenu(), place = place, closed = place.tabs.closedLast.prefix(15)
        menu.addItem(.sectionHeader(title: String(localized: "Closed Tabs")))
        for id in closed {
            if let gone = place.tabs.closedFolders?.last(where: { $0.folder.id == id }) {
                menu.add(gone.folder.name) { place.reopen(id) }.image = .symbol("folder")
            }
            guard let page = place.tabs.closed.last(where: { $0.id == id }) else { continue }
            let item = menu.add(page.name ?? (page.title.isEmpty ? BrowserHistory.bare(page.address) : page.title)) {
                place.reopen(page.id)
            }
            let icon = SiteIcons.of(place.app).icon(page.address)?.copy() as? NSImage
            icon?.size = NSSize(width: Metrics.iconSlot, height: Metrics.iconSlot)
            item.image = icon ?? .symbol("safari")
            item.toolTip = page.address
        }
        if closed.isEmpty { menu.add(String(localized: "None Yet")) {}.isEnabled = false }
        menu.addItem(.separator())
        OtherMacs.of(place.app).add(to: menu, place)
        menu.add(String(localized: "Show All History…")) { place.showCommand(.history) }
        menu.add(String(localized: "Clear History…")) {
            Task { await BrowserHistory.askToClear(place.app) }
        }
        menu.addItem(.separator())
        let after = NSMenu(), now = place.all.unusedHours ?? PlaceSpaces.usualHours
        for (hours, name) in PlaceSpaces.unusedChoices {
            after.add(name) { place.all.unusedHours = hours }.state = hours == now ? .on : .off
        }
        after.addItem(.separator())
        after.add(String(localized: "Pinned tabs and folders stay")) {}.isEnabled = false
        after.autoenablesItems = false
        menu.autoenablesItems = false
        menu.add(String(localized: "Close Unused Tabs"), submenu: after)
        return menu
    }

    func menu(ofSpace id: String) -> NSMenu? {
        guard let space = place.all.spaces.first(where: { $0.id == id }) else { return nil }
        let menu = NSMenu(), place = place
        if space.isPrivate == true {
            menu.add(String(localized: "Close Private Space")) { place.all.remove(id) }
            return menu
        }
        if place.isShut(id) {
            menu.add(String(localized: "Unlock…")) { place.unlock(id) }
            return menu
        }
        menu.add(String(localized: "Rename Space…")) {
            Self.ask(String(localized: "Rename Space"), space.name) { name in place.all.change(id) { $0.name = name } }
        }
        let icons = NSMenu()
        for icon in PlaceSpaces.icons {
            let item = icons.add(icon.replacingOccurrences(of: ".", with: " ").capitalized) {
                place.all.change(id) { $0.icon = icon }
            }
            item.image = .symbol(icon)
            item.state = icon == space.icon ? .on : .off
        }
        menu.add(String(localized: "Icon"), submenu: icons)
        menu.add(String(localized: "Logins of Its Own")) { place.changeLogins(of: id) }.state =
            space.ownLogins == true ? .on : .off
        if OtherMacs.of(place.app).folder != nil, space.locks != true {
            let same = menu.add(String(localized: "Same on My Other Macs")) { place.changeSame(of: id) }
            same.state = space.times == nil ? .off : .on
            same.toolTip = String(
                localized: "Its pinned tabs and folders. Other tabs stay on the Mac they’re open on.")
        }
        place.addLock(to: menu, of: space)
        guard place.all.kept.spaces.count > 1 else { return menu }
        menu.add(String(localized: "Sites That Open Here"), submenu: sitesMenu(of: id))
        menu.addItem(.separator())
        let delete = menu.add(String(localized: "Delete Space…")) { place.askToDelete(space: id) }
        if !place.all.canDoWithout(id) {
            delete.isEnabled = false
            delete.toolTip = String(localized: "Another space has to stay open.")
        }
        return menu
    }

    private static func ask(
        _ title: String, _ now: String = "", about: String = "", then: @escaping @MainActor (String) -> Void
    ) {
        Task {
            let name = await prompt(title, about, initial: now)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !name.isEmpty { then(name) }
        }
    }

    /// Makes a folder, which is there at once with its name to be typed over. Made from a site's icon while the list is
    /// closed, it keeps the name it has.
    func newFolder(with tabs: [String] = []) {
        let made = place.tabs.makeGroup(String(localized: "New Folder"), with: tabs)
        update()
        rename(folder: made)
    }
    private func rename(folder id: String) {
        guard isSeen, let name = names[id] else { return }
        list.scrollToVisible(name.frame)
        name.rename { [weak self] name in
            if let name, let place = self?.place, let space = place.all.space(ofFolder: id) {
                place.all.spaces[space].tabs.change(group: id) { $0.name = name }
            }
            self?.update()
        }
    }

    private func rename(tab id: String) {
        guard let row = row(id) else { return }
        list.scrollToVisible(row.frame)
        row.rename { [weak self] name in
            if let name, let place = self?.place, let space = place.all.space(of: id) {
                place.all.spaces[space].tabs.name(id, name)
            }
            self?.update()
        }
    }

    /// The part of the list with nothing on it.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard scroll.frame.contains(convert(event.locationInWindow, from: nil)), !scroll.isHidden else { return nil }
        let menu = newTabMenu()
        menu.addItem(.separator())
        let more = addMenu()
        for item in more.items {
            more.removeItem(item)
            menu.addItem(item)
        }
        return menu
    }

    private static var colors: [(name: String, color: NSColor)] {
        [
            (String(localized: "Blue"), .systemBlue), (String(localized: "Green"), .systemGreen),
            (String(localized: "Purple"), .systemPurple), (String(localized: "Orange"), .systemOrange),
            (String(localized: "Pink"), .systemPink), (String(localized: "Teal"), .systemTeal)
        ]
    }
    /// Quiet unless the user gave it a colour: the sites' icons are what is told apart by colour in the list.
    static func tint(_ group: PlaceTabs.Group) -> NSColor {
        group.tint.map { colors[Int($0.magnitude % UInt(colors.count))].color } ?? .secondaryLabelColor
    }
}
