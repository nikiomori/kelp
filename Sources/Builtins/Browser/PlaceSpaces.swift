// The browser's spaces as data: each has its own pinned sites, folders and tabs, and one of them shows.
import Core
import Foundation

struct PlaceSpaces: Codable, Equatable {
    struct Space: Codable, Equatable, Identifiable {
        let id: String
        var name: String, icon: String, tabs = PlaceTabs()
        /// Set on the space that is never written down (PrivatePages.swift).
        var isPrivate: Bool?
        /// Whether its pages have logins of their own (SpaceLogins.swift).
        var ownLogins: Bool?
        /// Whether it opens only for the Mac's owner (SpaceLock.swift).
        var locks: Bool?
        /// Set on one that is the same on the user's other Macs (SpaceSync.swift).
        var times: SpaceTimes?
    }
    var spaces: [Space], current: String
    /// How wide the note beside a page is. nil: as it comes.
    var besideWidth: Double?
    /// After how many hours a tab not looked at closes. nil: a week; 0: never.
    var unusedHours: Int?
    /// The sites whose links open in a space of their own, each with that space's id.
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
    func space(_ id: String) -> Space? { spaces.first { $0.id == id } }
    /// The space that holds a tab.
    func space(of page: String) -> Int? { spaces.firstIndex { $0.tabs[page] != nil } }
    /// The id of that space.
    func space(holding page: String) -> String? { space(of: page).map { spaces[$0].id } }
    func space(ofFolder id: String) -> Int? { spaces.firstIndex { $0.tabs.group(id) != nil } }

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

    /// Adds a space with folders of pages, all but the first closed up, and a new tab in front. Brought once more, the
    /// space there is gets only the pages it hasn't.
    mutating func add(_ name: String, _ folders: [BrowserImport.Folder]) {
        let there = spaces.first { $0.name == name && $0.isPrivate != true }
        if let there { current = there.id } else { add(name) }
        var made = there?.tabs ?? PlaceTabs()
        let had = Set(made.pages.flatMap { [$0.address, $0.pinnedAt ?? ""] })
        for folder in folders {
            let links = folder.links.filter { !had.contains($0.address) }
            guard !links.isEmpty else { continue }
            var group = made.groups.first { $0.name == folder.name && $0.live == nil }
            if group == nil {
                let new = PlaceTabs.Group(id: UUID().uuidString, name: folder.name, folded: !made.groups.isEmpty)
                made.groups.append(new)
                group = new
            }
            made.pages += links.map {
                .init(
                    id: UUID().uuidString, address: $0.address, title: String($0.title.prefix(200)), group: group?.id,
                    pinnedAt: $0.address)
            }
        }
        if there == nil { made.open(PlaceTabs.blank) } else { made.tidy() }
        tabs = made
    }

    mutating func change(_ id: String, _ change: (inout Space) -> Void) {
        if let index = spaces.firstIndex(where: { $0.id == id }) { change(&spaces[index]) }
    }

    /// Takes a space away with its tabs. The last one that is always open stays.
    mutating func remove(_ id: String) {
        guard canDoWithout(id), let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces.remove(at: index)
        rules = rules?.filter { $0.value != id }
        if current == id { current = spaces[..<index].last { $0.locks != true }?.id ?? alwaysOpen }
    }

    /// Shows the next space or the one before, past those that are shut, and stops at the ends.
    mutating func step(_ by: Int, past shut: Set<String> = []) {
        var next = index + by
        while spaces.indices.contains(next), shut.contains(spaces[next].id) { next += by }
        if spaces.indices.contains(next) { current = spaces[next].id }
    }

    /// The space an address's links open in. A site is its whole domain: gist.github.com is github.com.
    func rule(for address: String) -> String? { AgentSites.site(of: address).flatMap { rules?[$0] } }
    /// Makes a site's links open in a space, or with none, takes its rule away.
    mutating func rule(_ address: String, to space: String?) {
        guard let site = AgentSites.site(of: address) else { return }
        rules = (rules ?? [:]).filter { $0.key != site }.merging(space.map { [site: $0] } ?? [:]) { $1 }
    }

    /// Shows a tab, in whichever space it is.
    mutating func show(_ page: String) {
        guard let index = space(of: page) else { return }
        current = spaces[index].id
        spaces[index].tabs.front = page
    }

    /// Moves a tab, with the one beside it, to the end of another space: a kept one is pinned there. The user stays
    /// where they are.
    mutating func send(_ page: String, to id: String) {
        guard let from = space(of: page), let to = spaces.firstIndex(where: { $0.id == id }), from != to,
            spaces[from].isPrivate == spaces[to].isPrivate   // its page has the cookies of where it is
        else { return }
        let unit = spaces[from].tabs.unit(page), split = spaces[from].tabs.split(page)
        var moved = spaces[from].tabs.pages.filter { unit.contains($0.id) }
        let closed = spaces[from].tabs.closed
        for page in moved { spaces[from].tabs.close(page.id) }
        spaces[from].tabs.closed = closed   // they went, they aren't closed
        for index in moved.indices {
            if moved[index].project != nil { moved[index].pinnedAt = nil }
            (moved[index].group, moved[index].opener, moved[index].project) = (nil, nil, nil)
        }
        spaces[to].tabs.pages += moved
        if let split { spaces[to].tabs.splits = (spaces[to].tabs.splits ?? []) + [split] }
        spaces[to].tabs.tidy()
        if spaces[to].tabs.front == nil { spaces[to].tabs.front = page }
    }
    /// Moves a folder with its tabs there, under the others.
    mutating func send(folder id: String, to other: String) {
        guard let from = space(ofFolder: id), let to = spaces.firstIndex(where: { $0.id == other }), from != to,
            spaces[from].isPrivate == spaces[to].isPrivate, let folder = spaces[from].tabs.take(folder: id)
        else { return }
        spaces[to].tabs.bring(folder, at: PlaceTabs.Spot.last)
    }
}
