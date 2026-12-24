// The right-click menus of the browser's side: a tab's, and a folder's with its name and colour.
import AppKit
import Core
import DesignKit
import KelpKit

extension PlaceSidebar {
    func menu(for id: String) -> NSMenu? {
        guard let page = place.tabs[id] else { return nil }
        let menu = NSMenu(), place = place, isPrivate = place.all.isPrivate
        menu.autoenablesItems = false
        addPins(to: menu, page)
        let groups = NSMenu()
        groups.add(String(localized: "New Folder")) { [weak self] in self?.newFolder(with: id) }
        for group in place.tabs.groups where group.id != page.group && group.live == nil {
            groups.add(group.name) { place.tabs.put(id, in: group.id) }
        }
        menu.add(String(localized: "Move to Folder"), submenu: groups)
        if page.group != nil, page.project == nil {
            menu.add(String(localized: "Remove from Folder")) { place.tabs.put(id, in: nil) }
        }
        if !isPrivate, place.all.kept.spaces.count > 1 {
            let spaces = NSMenu()
            for space in place.all.kept.spaces where space.id != place.all.current {
                spaces.add(space.name) { place.all.send(id, to: space.id) }
            }
            menu.add(String(localized: "Move to Space"), submenu: spaces)
            if let site = AgentSites.site(of: page.address) {
                let here = place.all.rule(for: page.address) == place.all.current
                menu.add(String(localized: "Open \(site) Links from Other Apps Here")) {
                    place.all.rule(page.address, on: !here)
                }.state = here ? .on : .off
            }
        }
        if place.tabs.split(id) != nil {
            menu.add(String(localized: "Close Split View")) { place.tabs.unsplit(id) }
        } else if let front = place.tabs.front, front != id {
            menu.add(String(localized: "Open in Split View")) { place.split(front, with: id) }
        }
        menu.add(String(localized: "Copy Address")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(page.address, forType: .string)
        }.isEnabled = !page.address.hasPrefix(PlaceTabs.blank)
        menu.add(String(localized: "Duplicate Tab")) { place.open(page.address, from: place.live[id]) }
        if let tab = place.live[id], let sound = tab.sound { menu.add(sound.action) { tab.toggleSound() } }
        if !isPrivate {
            menu.addItem(.separator())
            menu.add(String(localized: "Show Beside Agents")) { place.showBesideAgents(id) }
        }
        menu.addItem(.separator())
        if place.ending(id) == .sleep { menu.add(String(localized: "Put to Sleep")) { place.finish(id) } }
        if page.project == nil { menu.add(String(localized: "Close Tab")) { place.close(id) } }
        let kept = place.tabs.unit(id),
            others = place.tabs.pages.filter { !kept.contains($0.id) && !$0.stays }.map(\.id)
        menu.add(String(localized: "Close Other Tabs")) { others.forEach(place.close) }.isEnabled =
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
        if !place.all.isPrivate, place.all.kept.spaces.count > 1 {
            let spaces = NSMenu()
            for space in place.all.kept.spaces where space.id != place.all.current {
                spaces.add(space.name) { place.all.send(folder: id, to: space.id) }
            }
            menu.add(String(localized: "Move to Space"), submenu: spaces)
        }
        menu.addItem(.separator())
        if place.ending(folder: id) == .sleep {
            menu.add(String(localized: "Put Its Tabs to Sleep")) { place.finishFolder(id) }
        }
        menu.add(String(localized: "Remove Folder, Keep Tabs")) { place.tabs.ungroup(id) }
        menu.add(String(localized: "Close Folder")) { place.closeFolder(id) }
        return menu
    }

    /// The plus at the side's foot: a folder, one that fills itself, or a space.
    func addMenu() -> NSMenu {
        let menu = NSMenu(), place = place, live = NSMenu()
        menu.add(String(localized: "New Folder")) { [weak self] in self?.newFolder() }
        live.autoenablesItems = false
        func add(_ title: String, _ name: String, _ source: PlaceTabs.Live) {
            live.add(title) { place.tabs.makeLive(name, from: source) }
                .isEnabled = !place.tabs.groups.contains { $0.live == source }
        }
        add(String(localized: "Mine, in All Projects"), String(localized: "My Pull Requests"), .init())
        if !place.app.repos.isEmpty { live.addItem(.separator()) }
        for repo in place.app.repos { add(repo.name, repo.name, .init(project: repo.id)) }
        menu.add(String(localized: "New Folder of Open Pull Requests"), submenu: live)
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
        menu.add(String(localized: "Reopen Closed Tab")) { place.tabs.reopen() }.isEnabled = !place.tabs.closedLast
            .isEmpty
        return menu
    }

    /// The tabs and folders closed last, newest first, and when unused ones close by themselves.
    func closedMenu() -> NSMenu {
        let menu = NSMenu(), place = place, closed = place.tabs.closedLast.prefix(15)
        menu.addItem(.sectionHeader(title: String(localized: "Closed Tabs")))
        for id in closed {
            if let gone = place.tabs.closedFolders?.last(where: { $0.folder.id == id }) {
                menu.add(gone.folder.name) { place.tabs.reopen(id) }.image = .symbol("folder")
            }
            guard let page = place.tabs.closed.last(where: { $0.id == id }) else { continue }
            let item = menu.add(page.title.isEmpty ? BrowserHistory.bare(page.address) : page.title) {
                place.tabs.reopen(page.id)
            }
            let icon = SiteIcons.of(place.app).icon(page.address)?.copy() as? NSImage
            icon?.size = NSSize(width: Metrics.iconSlot, height: Metrics.iconSlot)
            item.image = icon ?? .symbol("safari")
            item.toolTip = page.address
        }
        if closed.isEmpty { menu.add(String(localized: "None Yet")) {}.isEnabled = false }
        menu.addItem(.separator())
        menu.add(String(localized: "Show All History…")) { place.showCommand(history: true) }
        menu.add(String(localized: "Clear History…")) {
            Task { await BrowserHistory.askToClear() }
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
        guard place.all.kept.spaces.count > 1 else { return menu }
        menu.addItem(.separator())
        menu.add(String(localized: "Delete Space…")) {
            Task {
                let sure = await confirm(
                    String(localized: "Delete the space “\(space.name)”?"),
                    detail: String(localized: "Its tabs, pinned sites and folders go with it."),
                    action: String(localized: "Delete"), destructive: true)
                if sure { place.all.remove(id) }
            }
        }
        return menu
    }

    private static func ask(_ title: String, _ now: String = "", then: @escaping @MainActor (String) -> Void) {
        Task {
            let name = await prompt(title, "", initial: now)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !name.isEmpty { then(name) }
        }
    }

    /// Makes a folder, which is there at once with its name to be typed over.
    func newFolder(with tab: String? = nil) {
        let made = place.tabs.makeGroup(String(localized: "New Folder"), with: tab)
        update()
        rename(folder: made)
    }
    private func rename(folder id: String) {
        guard let name = names[id] else { return }
        list.scrollToVisible(name.frame)
        name.rename { [weak self] name in
            guard let place = self?.place, let space = place.all.space(ofFolder: id) else { return }
            place.all.spaces[space].tabs.change(group: id) { $0.name = name }
        }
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
        group.tint.map { colors[$0 % colors.count].color } ?? .secondaryLabelColor
    }
}
