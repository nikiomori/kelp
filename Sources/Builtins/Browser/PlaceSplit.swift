// Tabs shown together: side by side, one above another, or both. In the list they are one thing.
import AppKit
import KelpKit

extension PlaceTabs {
    enum Side: CaseIterable { case left, right, top, bottom }
    enum Arrangement: CaseIterable { case columns, rows, grid }

    /// Columns from the left, each with its pages from the top.
    struct Split: Hashable {
        /// `part`: how much of the room it has, against the others there.
        struct Cell: Hashable { var tab: String, part = 1.0 }
        struct Column: Hashable { var cells: [Cell], part = 1.0 }
        /// What can be dragged: the edge after a column, or after a page in one.
        enum Edge: Hashable { case column(Int), cell(Int, Int) }
        static let most = 4
        var columns: [Column]

        var all: [String] { columns.flatMap { $0.cells.map(\.tab) } }
        /// The one that stands for them in the list.
        var lead: String { columns[0].cells[0].tab }
    }
}

extension PlaceTabs.Split {
    init(left: String, right: String, share: Double = 0.5) {
        columns = [
            Column(cells: [Cell(tab: left)], part: share), Column(cells: [Cell(tab: right)], part: 1 - share)
        ]
    }
    init(_ tab: String, with other: String, at side: PlaceTabs.Side) {
        columns = [Column(cells: [Cell(tab: tab)])]
        insert(other, at: side, of: tab)
    }
    init(_ tabs: [String], as way: PlaceTabs.Arrangement) {
        let cells = tabs.map { Cell(tab: $0) }
        switch way {
        case .columns: columns = cells.map { Column(cells: [$0]) }
        case .rows: columns = [Column(cells: cells)]
        case .grid:   // read in rows: of four, the second is at the first one's right; of three, two share the right
            columns =
                cells.count < 4
                ? [Column(cells: Array(cells.prefix(1))), Column(cells: Array(cells.dropFirst()))]
                : [0, 1].map { side in Column(cells: cells.indices.filter { $0 % 2 == side }.map { cells[$0] }) }
        }
    }

    /// Adds a tab at a side of one of them. The new one and those in line with it get the same room.
    mutating func insert(_ new: String, at side: PlaceTabs.Side, of tab: String) {
        for (at, column) in columns.enumerated() {
            guard let row = column.cells.firstIndex(where: { $0.tab == tab }) else { continue }
            let after = side == .right || side == .bottom ? 1 : 0
            if side == .left || side == .right {
                columns.insert(Column(cells: [Cell(tab: new)]), at: at + after)
                for index in columns.indices { columns[index].part = 1 / Double(columns.count) }
            } else {
                columns[at].cells.insert(Cell(tab: new), at: row + after)
                let part = 1 / Double(columns[at].cells.count)
                for index in columns[at].cells.indices { columns[at].cells[index].part = part }
            }
            return
        }
    }
    /// Those of them that `holds`; nil when fewer than two are left.
    func only(_ holds: (String) -> Bool) -> Self? {
        var left = self
        for at in left.columns.indices { left.columns[at].cells.removeAll { !holds($0.tab) } }
        left.columns.removeAll(where: \.cells.isEmpty)
        return left.all.count > 1 ? left : nil
    }
    func named(_ names: [String: String]) -> Self {
        var new = self
        for at in columns.indices {
            for row in columns[at].cells.indices {
                new.columns[at].cells[row].tab = names[columns[at].cells[row].tab] ?? columns[at].cells[row].tab
            }
        }
        return new
    }

    /// Moves an edge to a part of the whole width or height. Neither side is squeezed away.
    mutating func move(_ edge: Edge, to place: Double) {
        func moved(_ parts: [Double], _ at: Int) -> [Double] {
            guard parts.indices.contains(at + 1) else { return parts }
            let both = parts[at] + parts[at + 1], before = parts[..<at].reduce(0, +)
            var new = parts
            new[at] = min(max(place * parts.reduce(0, +) - before, both * 0.2), both * 0.8)
            new[at + 1] = both - new[at]
            return new
        }
        switch edge {
        case .column(let at):
            for (index, part) in moved(columns.map(\.part), at).enumerated() { columns[index].part = part }
        case .cell(let column, let at):
            guard columns.indices.contains(column) else { return }
            let parts = moved(columns[column].cells.map(\.part), at)
            for (index, part) in parts.enumerated() { columns[column].cells[index].part = part }
        }
    }

    /// Where each page stands, in the order of `all`, and the edges between them.
    func frames(in room: NSRect, gap: CGFloat) -> (pages: [NSRect], edges: [Edge: NSRect]) {
        func spans(_ parts: [Double], _ length: CGFloat) -> [(at: CGFloat, size: CGFloat)] {
            let free = max(length - gap * CGFloat(parts.count - 1), 0), whole = max(parts.reduce(0, +), 0.001)
            var at: CGFloat = 0
            return parts.enumerated().map { index, part in
                let isLast = index == parts.count - 1
                let size = isLast ? max(length - at, 0) : (free * part / whole).rounded()
                defer { at += size + gap }
                return (at, size)
            }
        }
        var pages: [NSRect] = [], edges: [Edge: NSRect] = [:]
        for (at, across) in spans(columns.map(\.part), room.width).enumerated() {
            let x = room.minX + across.at
            if at < columns.count - 1 {
                edges[.column(at)] = NSRect(x: x + across.size, y: room.minY, width: gap, height: room.height)
            }
            let cells = columns[at].cells
            for (row, down) in spans(cells.map(\.part), room.height).enumerated() {
                let page = NSRect(x: x, y: room.minY + down.at, width: across.size, height: down.size)
                pages.append(page)
                if row < cells.count - 1 {
                    edges[.cell(at, row)] = NSRect(x: x, y: page.maxY, width: across.size, height: gap)
                }
            }
        }
        return (pages, edges)
    }
}

extension PlaceTabs.Split: Codable {
    private enum Keys: String, CodingKey { case columns, left, right, share }
    /// Kept as two halves before there could be more. Those are still written, for an earlier Kelp to read.
    init(from decoder: Decoder) throws {
        let kept = try decoder.container(keyedBy: Keys.self)
        if let columns = try kept.decodeIfPresent([Column].self, forKey: .columns) {
            var seen: Set<String> = []
            if let split = Self(columns: columns).only({ seen.insert($0).inserted }) {
                self = split
                return
            }
        }
        self.init(
            left: try kept.decode(String.self, forKey: .left), right: try kept.decode(String.self, forKey: .right),
            share: try kept.decodeIfPresent(Double.self, forKey: .share) ?? 0.5)
    }
    func encode(to encoder: Encoder) throws {
        var kept = encoder.container(keyedBy: Keys.self)
        try kept.encode(columns, forKey: .columns)
        try kept.encode(all[0], forKey: .left)
        try kept.encode(all[1], forKey: .right)
        try kept.encode(0.5, forKey: .share)
    }
}

extension PlaceTabs.Split.Cell: Codable {
    private enum Keys: String, CodingKey { case tab, part }
    init(from decoder: Decoder) throws {
        let kept = try decoder.container(keyedBy: Keys.self)
        self.init(tab: try kept.decode(String.self, forKey: .tab))
        part = try kept.decodeIfPresent(Double.self, forKey: .part) ?? 1
    }
}
extension PlaceTabs.Split.Column: Codable {
    private enum Keys: String, CodingKey { case cells, part }
    init(from decoder: Decoder) throws {
        let kept = try decoder.container(keyedBy: Keys.self)
        self.init(cells: try kept.decode([PlaceTabs.Split.Cell].self, forKey: .cells))
        part = try kept.decodeIfPresent(Double.self, forKey: .part) ?? 1
    }
}

extension PlaceTabs {
    func split(_ id: String?) -> Split? { id.flatMap { id in splits?.first { $0.all.contains(id) } } }
    /// A tab with those shown beside it, the first one first.
    func unit(_ id: String) -> [String] { split(id)?.all ?? [id] }

    /// Shows `other` at a side of `id`, where `id` stands, and with those already beside it while there is room. A tab
    /// that stays keeps its place when the other doesn't, and so does a pull request's: its page goes on in a tab of
    /// its own among the loose ones. Returns those new tabs, by the ids of the ones they came from.
    @discardableResult
    mutating func split(_ id: String, with other: String, at side: Side = .right) -> [String: String] {
        guard id != other, let one = self[id], let two = self[other] else { return [:] }
        unsplit(other)
        // A live folder takes only its own, so a link opened from one of them doesn't bring others in.
        let isLive = [one, two].map { group($0.group)?.live != nil }
        let joins = !isLive[0] && split(id).map { $0.all.count < Split.most } == true
        if !joins { unsplit(id) }
        let beside = joins ? unit(id) : [id]
        var made: [String: String] = [:]
        if one.stays != two.stays || isLive.contains(true) {
            for page in (beside + [other]).compactMap({ self[$0] }) {
                if page.stays { made[page.id] = goOn(page) } else if page.group != nil { move(page.id, to: .loose(0)) }
            }
        }
        let first = made[id] ?? id, second = made[other] ?? other
        var now = Split(first, with: second, at: side)
        if joins, let was = split(id) {
            now = was.named(made)
            now.insert(second, at: side, of: first)
        }
        // They stand where the one that was loose does, or where `id` does.
        let goesOn = made[id] != nil && made[other] == nil, stays = goesOn ? second : first
        for tab in now.all where goesOn ? tab != second : tab == second {
            guard let place = self[stays], var page = index(tab).map({ pages.remove(at: $0) }), let at = index(stays)
            else { continue }
            (page.tile, page.group, page.project) = (place.tile, place.group, nil)
            page.pinnedAt = place.stays ? page.pinnedAt ?? page.address : nil
            pages.insert(page, at: at + 1)
        }
        keep(now, for: joins && made.isEmpty ? beside[0] : stays)
        return made
    }
    /// Shows several together. When some stay and others don't, the pages of all those that stay go on in new tabs.
    mutating func split(_ ids: [String], as way: Arrangement) -> [String: String] {
        let all = ids.compactMap { self[$0] }
        let isMixed = Set(all.map(\.stays)).count > 1 || all.contains { group($0.group)?.live != nil }
        var made: [String: String] = [:]
        if isMixed { for page in all where page.stays { made[page.id] = goOn(page) } }
        let new = all.map { made[$0.id] ?? $0.id }
        for (last, next) in zip(new, new.dropFirst()) { split(last, with: next) }
        if let first = new.first { arrange(first, as: way) }
        return made
    }
    /// Shows `other` where `id` is among those beside it, and `id` goes back to the list.
    @discardableResult
    mutating func split(_ id: String, takenBy other: String) -> [String: String] {
        guard let was = split(id), let near = was.all.first(where: { $0 != id }), !was.all.contains(other) else {
            return [:]
        }
        unsplit(id)
        var made = split(near, with: other)
        let next = made[near] ?? near, names = made.merging([id: made[other] ?? other]) { own, _ in own }
        if split(next) != nil { keep(was.named(names), for: unit(next)[0]) }
        made[id] = nil
        return made
    }
    /// Takes a split in the place of the one `lead` stood for, or of that tab alone.
    private mutating func keep(_ split: Split, for lead: String) {
        order = shelf.filter { $0 == lead || !split.all.contains($0) }.map { $0 == lead ? split.lead : $0 }
        splits = (splits ?? []).filter { !$0.all.contains(where: split.all.contains) } + [split]
        tidy()
    }
    /// Puts a tab that came back beside those it closed from, as far as they are alone or still together.
    mutating func rejoin(_ id: String, _ was: Split) {
        let there = was.only { self[$0] != nil && unit($0).allSatisfy(was.all.contains) }
        guard let there, there.all.contains(id) else { return }
        splits = (splits ?? []).filter { !$0.all.contains(where: there.all.contains) } + [there]
        tidy()   // takes it apart if they are no longer alike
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

    /// Takes a tab from those beside it. Each has a place of its own again, in the order they stood.
    mutating func unsplit(_ id: String) {
        guard let split = split(id), let near = split.all.first(where: { $0 != id }) else { return }
        let at = shelf.firstIndex(of: split.lead), left = split.only { $0 != id }
        splits?.removeAll { $0 == split }
        if let left { splits?.append(left) }
        if let at { place(split.lead == id ? [id, near] : [split.lead, id], at: at) }
        tidy()
    }
    /// Takes all of them from each other.
    mutating func unsplitAll(_ id: String) { for one in unit(id).dropFirst().reversed() { unsplit(one) } }

    mutating func resize(_ id: String, _ edge: Split.Edge, to place: Double) {
        guard let at = splits?.firstIndex(where: { $0.all.contains(id) }) else { return }
        splits?[at].move(edge, to: place)
    }
    mutating func arrange(_ id: String, as way: Arrangement) {
        guard let at = splits?.firstIndex(where: { $0.all.contains(id) }) else { return }
        guard let was = splits?[at] else { return }
        let new = Split(was.all, as: way)
        // Arranged so already, they stay in their order.
        if new.columns.map(\.cells.count) != was.columns.map(\.cells.count) { splits?[at] = new }
    }

    /// Whether they stand together in the list still: those that don't leave the split.
    mutating func tidySplits() {
        splits = splits?.compactMap { split in
            guard let lead = split.all.compactMap({ self[$0] }).first else { return nil }
            return split.only { id in
                self[id].map { $0.tile == lead.tile && $0.group == lead.group && $0.loose == lead.loose } == true
            }
        }
    }
}

extension BrowserPlace {
    /// Shows a tab at a side of another, in front. A tab made for a kept one's page takes the page as it is, and the
    /// chat that has it.
    func split(_ id: String, with other: String, at side: PlaceTabs.Side = .right) {
        show(other) { $0.split(id, with: other, at: side) }
    }
    /// Shows several beside a tab: two or three in a row, four in a grid.
    func split(_ id: String, with others: [String]) {
        show(id) { $0.split([id] + others, as: others.count > 2 ? .grid : .columns) }
    }
    /// Puts a tab let go over the page of another beside it, or in its place.
    func drop(_ id: String, _ drop: PlacePane.Drop, on other: String) {
        if let side = drop.side { return split(other, with: id, at: side) }
        show(id) { $0.split(other, takenBy: id) }
    }
    private func show(_ front: String, _ change: (inout PlaceTabs) -> [String: String]) {
        var tabs = tabs
        let made = change(&tabs)
        for (old, new) in made {
            (live[new], live[old], asleep[new], asleep[old]) = (live[old], nil, asleep[old], nil)
            AgentPages.of(app).move(tab: old, to: new)
        }
        tabs.front = made[front] ?? front
        self.tabs = tabs
    }

    /// What can be done with the pages a tab is shown with.
    func addSplit(to menu: NSMenu, _ id: String) {
        let count = tabs.unit(id).count, ways = NSMenu()
        for (name, way) in [
            (String(localized: "Side by Side"), PlaceTabs.Arrangement.columns),
            (String(localized: "One Above Another"), .rows), (String(localized: "Grid"), .grid)
        ] where way != .grid || count > 2 {
            ways.add(name) { [weak self] in self?.tabs.arrange(id, as: way) }
        }
        menu.add(String(localized: "Arrange Split View"), submenu: ways)
        if count > 2 { menu.add(String(localized: "Take Out of Split View")) { [weak self] in self?.tabs.unsplit(id) } }
        menu.add(String(localized: "Close Split View")) { [weak self] in self?.tabs.unsplitAll(id) }
    }
}
