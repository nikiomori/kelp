// Where the browser's tabs stand: the tiles, then the pinned tabs and the folders in any order, then the loose tabs.
// Two shown side by side are one there: they stand together and move together.
import Foundation

extension PlaceTabs {
    /// A place in the list, by how many stand over it, without what goes there.
    enum Spot: Equatable {
        case tile(Int), shelf(Int), folder(String, Int), loose(Int)
        static let last = Int.max
    }

    func split(_ id: String?) -> Split? { splits?.first { $0.left == id || $0.right == id } }
    /// A tab with the one shown beside it, the left one first.
    func unit(_ id: String) -> [String] { split(id).map { [$0.left, $0.right] } ?? [id] }
    /// The tabs with a place of their own: of two side by side, the left one.
    func leads(where holds: (Page) -> Bool) -> [Page] {
        let behind = Set(splits?.map(\.right) ?? [])
        return pages.filter { !behind.contains($0.id) && holds($0) }
    }
    /// What stands between the tiles and the line, from the top: the folders and the pinned tabs, by id.
    var shelf: [String] {
        let rows = leads { $0.pinned && !$0.tile }.map(\.id)
        let kept = (order ?? []).filter { rows.contains($0) || group($0) != nil }
        func first(_ folder: Group) -> Int { pages.firstIndex { $0.group == folder.id } ?? -1 }
        let folders = groups.filter { !kept.contains($0.id) }.sorted { first($0) < first($1) }.map(\.id)
        return kept + folders + rows.filter { !kept.contains($0) }
    }

    // MARK: moving

    /// Moves a tab, with the one beside it, or a folder with what is in it. An empty tab has nothing to pin, and a live
    /// folder takes only its own.
    mutating func move(_ id: String, to spot: Spot) { move([id], to: spot) }
    /// Moves several tabs, one under another. Those that can't stand there stay where they are.
    mutating func move(_ ids: [String], to spot: Spot) {
        let ids = ids.filter { takes($0, at: spot) }, units = ids.map(unit), all = units.flatMap { $0 }
        guard let first = ids.first else { return }
        if group(first) != nil {
            if case .shelf(let at) = spot { place([first], at: at) }
            return tidy()
        }
        let moved = all.compactMap { self[$0] }
        pages.removeAll { all.contains($0.id) }
        let there: [Page], at: Int
        switch spot {
        case .tile(let place): (there, at) = (leads(where: \.tile), place)
        case .shelf: (there, at) = ([], 0)
        case .folder(let folder, let place): (there, at) = (leads { $0.group == folder }, place)
        case .loose(let place): (there, at) = (leads(where: \.loose), place)
        }
        let next = there.indices.contains(at) ? index(there[at].id) : nil
        pages.insert(contentsOf: moved.map { $0.standing(at: spot) }, at: next ?? pages.count)
        if case .shelf(let at) = spot { place(units.map { $0[0] }, at: at) }
        tidy()
    }
    /// Whether a tab, with the one beside it, or a folder can stand there.
    func takes(_ id: String, at spot: Spot) -> Bool {
        if group(id) != nil { if case .shelf = spot { return true } else { return false } }
        let moved = unit(id).compactMap { self[$0] }, isEmpty = moved.contains { $0.address == Self.blank }
        switch spot {
        case .tile, .shelf: return !moved.isEmpty && !isEmpty
        case .folder(let folder, _):
            // An empty tab can wait for its page in a folder, but not beside one that is kept there.
            guard let folder = group(folder), !moved.isEmpty, moved.count == 1 || !isEmpty else { return false }
            return folder.live == nil || moved.allSatisfy { $0.group == folder.id }
        case .loose: return !moved.isEmpty
        }
    }
    /// Puts folders or pinned tabs at a place between the tiles and the line.
    mutating func place(_ ids: [String], at place: Int) {
        var now = shelf.filter { !ids.contains($0) }
        now.insert(contentsOf: ids, at: min(place, now.count))
        order = now
    }

    mutating func pin(_ id: String, tile: Bool = false) { move(id, to: tile ? .tile(Spot.last) : .shelf(Spot.last)) }
    mutating func unpin(_ id: String) { move(id, to: .loose(0)) }
    /// Pins a tab at the page it is on now.
    mutating func pinHere(_ id: String) { index(id).map { pages[$0].pinnedAt = pages[$0].address } }

    /// Puts a tab at the end of a folder, or takes it out of its own: kept there, it stays pinned, right under it.
    mutating func put(_ id: String, in folder: String?) {
        guard let page = self[id], page.group != folder else { return }
        if let folder { return move(id, to: .folder(folder, Spot.last)) }
        let under = shelf.firstIndex { $0 == page.group }.map { $0 + 1 } ?? Spot.last
        move(id, to: page.stays ? .shelf(under) : .loose(0))
    }

    /// Makes a folder, where the first of the tabs that go in it is pinned, or under the others.
    @discardableResult
    mutating func makeGroup(_ name: String, with ids: [String] = []) -> String {
        let at = shelf.firstIndex { id in ids.contains { unit($0)[0] == id } }
        let made = Group(id: UUID().uuidString, name: name)
        groups.append(made)
        place([made.id], at: at ?? Spot.last)
        move(ids, to: .folder(made.id, Spot.last))
        tidy()
        return made.id
    }

    /// Takes a folder away. What was kept in it is pinned in its place; a live one's pull requests are loose tabs.
    mutating func ungroup(_ id: String) {
        guard let folder = group(id) else { return }
        let inside = leads { $0.group == id && $0.stays }.map(\.id), at = shelf.firstIndex(of: id) ?? Spot.last
        groups.removeAll { $0.id == id }
        for index in pages.indices where pages[index].group == id {
            pages[index].group = nil
            if folder.live != nil { (pages[index].project, pages[index].pinnedAt) = (nil, nil) }
        }
        if folder.live == nil { place(inside, at: at) }
        tidy()
    }

    // MARK: side by side

    /// Shows `other` beside `id`, at its right or its left, where `id` stands. Each leaves the split it was in. A tab
    /// that stays keeps its place when the other doesn't, and so does a pull request's: its page goes on in a tab of
    /// its own among the loose ones. Returns those new tabs, by the ids of the ones they came from.
    @discardableResult
    mutating func split(_ id: String, with other: String, right: Bool = true) -> [String: String] {
        guard id != other, let one = self[id], let two = self[other] else { return [:] }
        for tab in [id, other] { unsplit(tab) }
        var made: [String: String] = [:]
        // A live folder takes only its own, so a link opened from one of them doesn't bring others in.
        if one.stays != two.stays || [one, two].contains(where: { group($0.group)?.live != nil }) {
            for page in [one, two] {
                if page.stays { made[page.id] = goOn(page) } else if page.group != nil { move(page.id, to: .loose(0)) }
            }
        }
        let first = made[id] ?? id, second = made[other] ?? other
        // Where the one that was loose stands, or `id`.
        let (stays, comes) = made[id] != nil && made[other] == nil ? (second, first) : (first, second)
        guard let place = self[stays], var page = index(comes).map({ pages.remove(at: $0) }),
            let at = index(stays)
        else { return made }
        (page.tile, page.group, page.project) = (place.tile, place.group, nil)
        page.pinnedAt = place.stays ? page.pinnedAt ?? page.address : nil
        pages.insert(page, at: at + 1)
        let pair = right ? Split(left: first, right: second) : Split(left: second, right: first)
        order = shelf.filter { $0 != comes }.map { $0 == stays ? pair.left : $0 }
        splits = (splits ?? []) + [pair]
        tidy()
        return made
    }
    /// Makes a loose tab of a kept one's page, which is back where it was pinned. Returns the new tab.
    private mutating func goOn(_ page: Page) -> String {
        var next = Page(id: UUID().uuidString, address: page.address, title: page.title, name: page.name)
        (next.beside, next.seen) = (page.beside, page.seen)
        pages.insert(next, at: pages.firstIndex(where: \.loose) ?? pages.count)
        if front == page.id { front = next.id }
        if let at = index(page.id) {
            pages[at].goHome()
            pages[at].beside = nil
        }
        return next.id
    }

    mutating func unsplit(_ id: String) {
        guard let split = split(id) else { return }
        // Each has a place of its own again, the right one under the left.
        if let at = shelf.firstIndex(of: split.left) {
            splits?.removeAll { $0 == split }
            place([split.left, split.right], at: at)
        } else {
            splits?.removeAll { $0 == split }
        }
    }
    mutating func share(_ id: String, _ share: Double) {
        guard let at = splits?.firstIndex(where: { $0.left == id || $0.right == id }) else { return }
        splits?[at].share = min(max(share, 0.2), 0.8)
    }

    // MARK: order

    /// Puts the tabs in the order they are listed in: the tiles, the folders and the pinned as `shelf` has them, the
    /// loose ones. A split whose two don't stand together goes, and a pull request's tab out of its folder is a tab
    /// like any other.
    mutating func tidy() {
        splits = splits.map { splits in
            splits.filter { split in
                guard let left = self[split.left], let right = self[split.right] else { return false }
                return left.tile == right.tile && left.group == right.group && left.loose == right.loose
            }
        }
        pages = pages.map(settled)
        let shelf = shelf, spots = Dictionary(uniqueKeysWithValues: shelf.enumerated().map { ($1, $0) })
        let places = Dictionary(pages.enumerated().map { ($1.id, $0) }) { first, _ in first }
        func key(_ page: Page) -> [Int] {
            let lead = unit(page.id)[0], place = places[lead] ?? 0, behind = lead == page.id ? 0 : 1
            if page.tile { return [0, 0, place, behind] }
            return page.loose ? [2, 0, place, behind] : [1, spots[page.group ?? lead] ?? 0, place, behind]
        }
        pages = pages.map { ($0, key($0)) }.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
        order = shelf
    }
    /// A tab as its folder makes it: in one it is kept, a live one has only its pull requests, and a folded one has out
    /// the tabs that were in front there.
    private func settled(_ tab: Page) -> Page {
        var page = tab
        let folder = group(page.group)
        if folder?.live == nil { page.project = nil }
        if folder == nil || folder?.live != nil && page.project == nil { page.group = nil }
        if page.group != nil, page.pinnedAt == nil, page.address != Self.blank { page.pinnedAt = page.address }
        if folder?.folded != true { page.out = nil } else if page.id == front { page.out = true }
        return page
    }
}

extension PlaceTabs.Page {
    /// Back where it was pinned, its page let go of.
    mutating func goHome() { (address, seen, out) = (pinnedAt ?? address, nil, nil) }
    /// Whether the user keeps it, pinned or in a folder. A pull request or an article is in its folder by itself.
    var isKept: Bool { stays && project == nil }
    /// Whether a kept tab went on from the page it was pinned at, not only to another part of it.
    var isAway: Bool {
        func bare(_ url: String) -> Substring {
            let bare = BrowserHistory.bare(url).prefix { $0 != "#" }
            return bare.hasSuffix("/") ? bare.dropLast() : bare
        }
        return project == nil && pinnedAt.map { bare($0) != bare(address) } == true
    }

    /// The tab as it is at a place: pinned, kept in a folder, or neither.
    fileprivate func standing(at spot: PlaceTabs.Spot) -> Self {
        var page = self
        page.tile = false
        switch spot {
        case .tile, .shelf:
            page.pinnedAt = pinnedAt ?? address
            if case .tile = spot { page.tile = true }
            (page.group, page.project) = (nil, nil)
        case .folder(let folder, _):
            if folder == group { return page }
            page.pinnedAt = pinnedAt ?? (address == PlaceTabs.blank ? nil : address)
            (page.group, page.project) = (folder, nil)
        case .loose: (page.pinnedAt, page.group, page.project) = (nil, nil, nil)
        }
        return page
    }
}
