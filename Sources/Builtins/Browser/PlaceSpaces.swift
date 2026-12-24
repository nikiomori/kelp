// The browser's spaces as data: each has its own pinned sites, folders and tabs, and one of them shows.
import Core
import Foundation

struct PlaceSpaces: Codable, Equatable {
    struct Space: Codable, Equatable, Identifiable {
        let id: String
        var name: String, icon: String, tabs = PlaceTabs()
        /// Set on the space that is never written down (PrivatePages.swift).
        var isPrivate: Bool?
    }
    var spaces: [Space], current: String
    /// How wide the side is, and whether it's hidden. nil: as it comes.
    var sideWidth: Double?, sideHidden: Bool?
    /// How wide what is beside a page is. nil: as it comes.
    var besideWidth: Double?
    /// After how many hours a tab not looked at closes. nil: a week; 0: never.
    var unusedHours: Int?
    /// The sites whose links from other apps open in a space of their own, each with that space's id.
    var rules: [String: String]?
    static let usualHours = 7 * 24
    static var unusedChoices: [(hours: Int, name: String)] {
        [
            (12, String(localized: "After 12 Hours")), (24, String(localized: "After a Day")),
            (usualHours, String(localized: "After a Week")), (30 * 24, String(localized: "After a Month")),
            (0, String(localized: "Never"))
        ]
    }
    static let icons = [
        "house", "briefcase", "book", "graduationcap", "cart", "airplane", "gamecontroller", "music.note", "heart",
        "leaf", "hammer", "star"
    ]

    init(_ tabs: PlaceTabs = PlaceTabs()) {
        let home = Space(id: UUID().uuidString, name: String(localized: "Home"), icon: Self.icons[0], tabs: tabs)
        (spaces, current) = ([home], home.id)
    }

    private var index: Int { spaces.firstIndex { $0.id == current } ?? 0 }
    /// The tabs of the space that shows.
    var tabs: PlaceTabs {
        get { spaces[index].tabs }
        set { spaces[index].tabs = newValue }
    }
    var pages: [PlaceTabs.Page] { spaces.flatMap(\.tabs.pages) }
    /// The space that holds a tab.
    func space(of page: String) -> Int? { spaces.firstIndex { $0.tabs[page] != nil } }

    mutating func closeUnused(kept: Set<String>, now: Date = .now) {
        let hours = unusedHours ?? Self.usualHours
        guard hours > 0 else { return }
        for index in spaces.indices {
            spaces[index].tabs.closeUnused(since: now.addingTimeInterval(-Double(hours) * 3600), kept: kept)
        }
    }

    /// Adds a space and shows it.
    mutating func add(_ name: String) {
        let used = Set(spaces.map(\.icon))
        let made = Space(id: UUID().uuidString, name: name, icon: Self.icons.first { !used.contains($0) } ?? "star")
        spaces.append(made)
        current = made.id
    }

    /// Adds a space with folders of pages, all but the first closed up, and a new tab in front.
    mutating func add(_ name: String, _ folders: [BrowserImport.Folder]) {
        add(name)
        var made = PlaceTabs()
        for (index, folder) in folders.enumerated() {
            let group = PlaceTabs.Group(
                id: UUID().uuidString, name: folder.name, color: index % PlaceTabs.colors, folded: index > 0)
            made.groups.append(group)
            made.pages += folder.links.map {
                .init(
                    id: UUID().uuidString, address: $0.address, title: String($0.title.prefix(200)), group: group.id,
                    pinnedAt: $0.address)
            }
        }
        made.open(PlaceTabs.blank)
        tabs = made
    }

    mutating func change(_ id: String, _ change: (inout Space) -> Void) {
        if let index = spaces.firstIndex(where: { $0.id == id }) { change(&spaces[index]) }
    }

    /// Takes a space away with its tabs. The last one stays.
    mutating func remove(_ id: String) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces.remove(at: index)
        rules = rules?.filter { $0.value != id }
        if current == id { current = spaces[max(index - 1, 0)].id }
    }

    /// Shows the next space or the one before, and stops at the ends.
    mutating func step(_ by: Int) {
        let next = index + by
        if spaces.indices.contains(next) { current = spaces[next].id }
    }

    /// The space an address's links from other apps open in. A site is its whole domain: gist.github.com is github.com.
    func rule(for address: String) -> String? { AgentSites.site(of: address).flatMap { rules?[$0] } }
    /// Makes a site's links from other apps open in the space that shows, or takes its rule away.
    mutating func rule(_ address: String, on: Bool) {
        guard let site = AgentSites.site(of: address) else { return }
        rules = (rules ?? [:]).filter { $0.key != site }.merging(on ? [site: current] : [:]) { $1 }
    }

    /// Shows a tab, in whichever space it is.
    mutating func show(_ page: String) {
        guard let index = space(of: page) else { return }
        current = spaces[index].id
        spaces[index].tabs.front = page
    }

    /// Moves a tab to the end of another space. The user stays where they are.
    mutating func send(_ page: String, to id: String) {
        guard let from = space(of: page), let to = spaces.firstIndex(where: { $0.id == id }), from != to,
            spaces[from].isPrivate == spaces[to].isPrivate,   // its page has the cookies of where it is
            var moved = spaces[from].tabs[page]
        else { return }
        let closed = spaces[from].tabs.closed
        spaces[from].tabs.close(page)
        spaces[from].tabs.closed = closed   // it went, it isn't closed
        (moved.group, moved.opener, moved.project) = (nil, nil, nil)
        if !moved.pinned { moved.pinnedAt = nil }
        let pins = spaces[to].tabs.pages.filter(\.pinned).count
        spaces[to].tabs.pages.insert(moved, at: moved.pinned ? pins : spaces[to].tabs.pages.count)
        if spaces[to].tabs.front == nil { spaces[to].tabs.front = page }
    }
}
