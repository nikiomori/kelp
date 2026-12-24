// A space that is the same on several Macs: its pinned tabs, its folders and their order. The loose tabs are each Mac's
// own. Each Mac says in its list (OtherMacs.swift) when it last changed or took away each of them, and takes from the
// others' what is newer than its own, so all end up with the same in whatever order they read. What another Mac closed
// is in Closed Tabs here, and a page that is open here stays, as a loose tab.
import AppKit
import Core
import KelpKit
import os

/// When what a space keeps was last changed on any Mac.
struct SpaceTimes: Codable, Equatable {
    /// By the ids of tabs and folders: those there are, and those taken away.
    var edited: [String: Date] = [:], gone: [String: Date] = [:]
    var arranged = Date.distantPast, named = Date.distantPast
    /// Limit: a Mac that was away longer brings back what was taken away meanwhile.
    static let longest = OtherMacs.longest

    /// How far ahead another Mac's clock may be. A time after that would win for good, so it counts as none.
    static let ahead: TimeInterval = 24 * 3600
    private static func canBe(_ time: Date) -> Bool { time.timeIntervalSinceNow < ahead }

    /// The times in a list, which could be anyone's.
    var checked: Self {
        func check(_ times: [String: Date]) -> [String: Date] {
            times.filter { UUID(uuidString: $0.key) != nil && Self.canBe($0.value) }
        }
        return Self(
            edited: check(edited), gone: check(gone), arranged: Self.canBe(arranged) ? arranged : .distantPast,
            named: Self.canBe(named) ? named : .distantPast)
    }
    /// The time of a change made now: after the last one, also when that was on a Mac whose clock is ahead.
    static func next(_ now: Date, after last: Date?) -> Date {
        guard let last, canBe(last) else { return now }
        return max(now, last.addingTimeInterval(0.001))
    }
}

extension PlaceSpaces.Space {
    /// What the Macs agree on of a pinned tab or a folder. What fills itself from a project is this Mac's.
    enum Kept: Equatable {
        case folder(name: String, tint: Int?, feed: String?, most: Int?)
        case page(home: String, name: String?, tile: Bool, folder: String?)
        var isFolder: Bool { if case .folder = self { true } else { false } }
    }
    var kept: [String: Kept] {
        var kept: [String: Kept] = [:]
        for group in tabs.groups where group.live == nil || group.live?.feed != nil {
            let feed = group.live?.feed
            kept[group.id] = .folder(name: group.name, tint: group.tint, feed: feed?.url, most: feed?.most)
        }
        for page in tabs.pages where page.stays && page.project == nil {
            guard let home = page.pinnedAt, MacTabs.isWeb(home) else { continue }
            kept[page.id] = .page(home: home, name: page.name, tile: page.tile, folder: page.group)
        }
        return kept
    }
    /// The tiles, then the pinned tabs and the folders, each with what is in it.
    var sequence: [String] {
        var inside: [String: [String]] = [:]
        for page in tabs.pages { page.group.map { inside[$0, default: []].append(page.id) } }
        return tabs.pages.filter { $0.tile && $0.group == nil }.map(\.id)
            + tabs.shelf.flatMap { tabs.group($0) == nil ? tabs.unit($0) : [$0] + (inside[$0] ?? []) }
    }

    /// Notes when the user changed something here. Taken from another Mac, a change has its time already.
    mutating func note(since old: Self, at now: Date = .now) {
        guard var times, old.times == times, old != self else { return }
        let was = old.kept, kept = kept
        func next(_ id: String) -> Date { SpaceTimes.next(now, after: times.edited[id] ?? times.gone[id]) }
        let isBack = kept.keys.contains { was[$0] == nil && times.gone[$0] != nil }   // it may stand elsewhere now
        for (id, item) in kept where was[id] != item { (times.edited[id], times.gone[id]) = (next(id), nil) }
        for id in Set(was.keys).union(times.edited.keys) where kept[id] == nil && tabs[id]?.isKept != true {
            (times.edited[id], times.gone[id]) = (nil, next(id))
        }
        // What came or went finds its place by what stands before it.
        func both(_ id: String) -> Bool { kept[id] != nil && was[id] != nil }
        if isBack || sequence.filter(both) != old.sequence.filter(both) {
            times.arranged = SpaceTimes.next(now, after: times.arranged)
        }
        if name != old.name || icon != old.icon { times.named = SpaceTimes.next(now, after: times.named) }
        times.gone = times.gone.filter { now.timeIntervalSince($0.value) < SpaceTimes.longest }
        self.times = times
    }

    /// Takes what is newer in another Mac's. `open` are the tabs whose pages are loaded here, `closed` those
    /// that were closed, and `taken` the ids that other spaces have: one that moves between two spaces comes once it
    /// left the first.
    /// Limit: a tab moved to another space on one Mac and changed later on a second stays in both places, one a Mac.
    mutating func take(_ other: Self, open: Set<String>, closed: [String: PlaceTabs.Page], taken: Set<String>) {
        guard var times = times?.checked, let theirs = other.times, id == other.id, locks != true else { return }
        let here = kept, there = other.kept, before = sequence
        let news = Set(there.keys).union(theirs.gone.keys).filter { id in
            // Pinned here at a page that no other Mac may have, a file say, it stays as it is on each.
            let isOwn = here[id] == nil && tabs[id]?.isKept == true
            if there[id] != nil, isOwn || taken.contains(id) { return false }
            guard let when = there[id] == nil ? theirs.gone[id] : theirs.edited[id] ?? .distantPast else {
                return false
            }
            guard let ours = here[id] == nil ? times.gone[id] : times.edited[id] ?? .distantPast else {
                return there[id] != nil
            }
            return when > ours || when == ours && Self.order(there[id], over: here[id])
        }
        // The folders first, for the tabs that go in them.
        for id in news.sorted() where there[id]?.isFolder == true { set(id, there[id]) }
        for id in news.sorted() where there[id]?.isFolder == false {
            let isOpen = open.contains(id) || tabs.front == id
            set(id, there[id], isOpen, closed[id], title: other.tabs[id]?.title ?? "")
        }
        close(theirs.gone.filter { news.contains($0.key) && there[$0.key] == nil }, open: open)
        for id in news { (times.edited[id], times.gone[id]) = (theirs.edited[id], theirs.gone[id]) }

        if (theirs.named, other.name, other.icon) > (times.named, name, icon) {
            (times.named, name, icon) = (theirs.named, other.name, other.icon)
        }
        let now = other.sequence.filter { there[$0] != nil }, ours = before.filter { here[$0] != nil }
        let newer = (theirs.arranged, now.joined()) > (times.arranged, ours.joined())
        arrange(newer ? Self.join(now, before) : Self.join(before, now))
        times.arranged = max(times.arranged, theirs.arranged)
        self.times = times
    }

    /// Which of two changes made at the same moment stays, the same on every Mac.
    private static func order(_ one: Kept?, over other: Kept?) -> Bool {
        (one.map { "\($0)" } ?? "") > (other.map { "\($0)" } ?? "")
    }

    /// Has it here as it is there. One that was closed here is back with what it had: where it went, the note beside it.
    private mutating func set(
        _ id: String, _ item: Kept?, _ isOpen: Bool = false, _ closed: PlaceTabs.Page? = nil, title: String = ""
    ) {
        let folder = tabs.closedFolders?.last { $0.folder.id == id }?.folder
        tabs.forget([id])
        switch item {
        case .folder(let name, let tint, let feed, let most):
            if tabs.group(id) == nil { tabs.groups.append(folder ?? .init(id: id, name: name, folded: true)) }
            guard let index = tabs.groups.firstIndex(where: { $0.id == id }) else { return }
            (tabs.groups[index].name, tabs.groups[index].tint) = (name, tint)
            let gone = tabs.groups[index].live?.feed?.gone
            tabs.groups[index].live = feed.map { .init(feed: .init(url: $0, most: most, gone: gone)) }
        case .page(let home, let name, let tile, let folder):
            if tabs[id] == nil {
                var page = closed ?? .init(id: id, address: home, title: title)
                (page.at, page.half, page.left, page.came) = (nil, nil, nil, .now)
                tabs.pages.append(page)
            }
            guard let index = tabs.index(id) else { return }
            // One that went on from its page stays where it is.
            if !isOpen, tabs.pages[index].address == tabs.pages[index].pinnedAt { tabs.pages[index].address = home }
            (tabs.pages[index].pinnedAt, tabs.pages[index].name) = (home, name)
            (tabs.pages[index].tile, tabs.pages[index].group) = (tile, folder.flatMap { tabs.group($0)?.id })
        case nil: break
        }
    }

    /// Closes what another Mac closed, at the times it did. A page that is open here, or an article, stays.
    private mutating func close(_ gone: [String: Date], open: Set<String>) {
        func goes(_ page: PlaceTabs.Page) -> Bool {
            gone[page.id] != nil || page.project != nil && page.group.flatMap { gone[$0] } != nil
        }
        for index in tabs.pages.indices where goes(tabs.pages[index]) {
            guard open.contains(tabs.pages[index].id) || tabs.front == tabs.pages[index].id else { continue }
            (tabs.pages[index].pinnedAt, tabs.pages[index].group, tabs.pages[index].project) = (nil, nil, nil)
            (tabs.pages[index].tile, tabs.pages[index].came) = (false, .now)
        }
        for folder in tabs.groups {
            guard let when = gone[folder.id] else { continue }
            let inside = tabs.pages.filter { $0.group == folder.id }
            if !inside.allSatisfy(goes) {
                tabs.ungroup(folder.id)   // what was put in it here meanwhile is pinned in its place
            } else if inside.isEmpty, folder.live == nil {
                tabs.groups.removeAll { $0.id == folder.id }
            } else {
                tabs.close(folder: folder.id, at: when)
            }
        }
        tabs.close(gone.filter { tabs[$0.key]?.stays == true })
    }

    /// The newer order, with what only the older one has after what stands before it there.
    static func join(_ newer: [String], _ older: [String]) -> [String] {
        var all = newer, known = Set(newer), last: String?
        for id in older {
            if known.insert(id).inserted { all.insert(id, at: last.flatMap(all.firstIndex).map { $0 + 1 } ?? 0) }
            last = id
        }
        return all
    }
    private mutating func arrange(_ order: [String]) {
        let there = Set(tabs.pages.filter(\.stays).map(\.id) + tabs.groups.map(\.id))
        guard sequence != order.filter(there.contains) else { return tabs.tidy() }
        let spots = Dictionary(order.enumerated().map { ($1, $0) }) { first, _ in first }
        tabs.pages = tabs.pages.enumerated().sorted {
            (spots[$0.element.id] ?? .max, $0.offset) < (spots[$1.element.id] ?? .max, $1.offset)
        }.map(\.element)
        tabs.order = order
        tabs.tidy()
    }
}

extension PlaceSpaces {
    mutating func note(since old: Self) {
        for index in spaces.indices where spaces[index].times != nil {
            if let before = old.space(spaces[index].id) { spaces[index].note(since: before) }
        }
    }
    /// Takes what is newer in the spaces of other Macs that are here too.
    mutating func take(_ others: [Space], open: Set<String>) {
        // Twice: what leaves a space the first time may come to another the second.
        for other in others + others {
            guard let index = spaces.firstIndex(where: { $0.id == other.id }) else { continue }
            let rest = spaces.indices.filter { $0 != index }.map { spaces[$0].tabs }
            let taken = Set(rest.flatMap { $0.pages.map(\.id) + $0.groups.map(\.id) })
            let closed = spaces.flatMap { $0.tabs.closed + ($0.tabs.closedFolders ?? []).flatMap(\.pages) }
            spaces[index].take(
                other, open: open, closed: Dictionary(closed.map { ($0.id, $0) }) { $1 }, taken: taken)
        }
        let here = Set(spaces.flatMap { $0.tabs.pages.map(\.id) + $0.tabs.groups.map(\.id) })
        for index in spaces.indices { spaces[index].tabs.forget(here) }
    }
}

extension BrowserPlace {
    /// Keeps a space the same as other Macs' from now on, or lets it be this Mac's own again. Begun once more, it takes
    /// what they have, as the first time.
    func changeSame(of id: String) {
        all.change(id) { $0.times = $0.times == nil ? SpaceTimes() : nil }
        Task { await OtherMacs.of(app).write() }
    }
    /// Changes the browser's tabs, also when it wasn't opened yet. What was `taken` from another Mac has its times.
    static func change(_ app: AppModel, taken: Bool = false, _ change: (inout PlaceSpaces) -> Void) {
        if let place = current(app), place.restored {
            place.takes = taken
            defer { place.takes = false }
            return change(&place.all)
        }
        guard app.uiState.loaded else { return NSSound.beep() }   // the tabs kept aren't known yet
        let old = kept(app) ?? PlaceSpaces()
        var all = old
        change(&all)
        if !taken { all.note(since: old) }
        app.uiState[key] = Logger.kelp("browser").attempt("keeping the browser's tabs") { try JSONValue.from(all) }
    }
    /// Has another Mac's space here too, under the id it has there, and shows it.
    func keepSame(_ space: PlaceSpaces.Space) {
        var all = all
        if all.space(space.id) == nil {
            var made = PlaceSpaces.Space(id: space.id, name: space.name, icon: space.icon, ownLogins: space.ownLogins)
            made.tabs.open(PlaceTabs.blank)
            all.spaces.append(made)
        }
        all.change(space.id) { $0.times = $0.times ?? SpaceTimes() }
        all.take([space], open: loaded)
        all.current = space.id
        self.all = all
        Task { await OtherMacs.of(app).write() }
    }
}
