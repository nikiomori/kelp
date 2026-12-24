// The browser's tabs as data: which there are, their folders, and which is in front (where each stands:
// PlaceTabs+Order.swift).
import Foundation

struct PlaceTabs: Codable, Equatable {
    struct Page: Codable, Hashable, Identifiable {
        let id: String
        var address: String, title = ""
        /// Pinned as its icon alone, over the list.
        var tile = false
        var group: String?
        /// The tab a link opened this one from.
        var opener: String?
        /// Where it was pinned or put in a folder, or the pull request a live folder has it for. Closed, the tab goes
        /// back there.
        var pinnedAt: String?
        /// The project whose pull request it stands for in a live folder.
        var project: String?
        /// What is shown beside it, by the address it has as one of the shell's tabs: a chat or a note.
        var beside: String?
        /// When it was last in front, or nil: never, or its page was let go of.
        var seen: Date?
        /// When it opened, for closing those left unused.
        var came: Date?

        /// `tile` was kept as `pinned` when every pinned tab was one.
        enum CodingKeys: String, CodingKey {
            case id, address, title, tile = "pinned", group, opener, pinnedAt, project, beside, seen, came
        }

        /// Whether closing it only lets go of its page: it's pinned, or kept in a folder.
        var stays: Bool { tile || pinnedAt != nil }
        /// Whether it's pinned on its own, as a tile or a row, and not in a folder.
        var pinned: Bool { stays && group == nil }
        /// Whether it stands under the line, with the tabs that close by themselves.
        var loose: Bool { !stays && group == nil }
        /// Whether it is on its pull request, or on a part of it (its files, its commits).
        func isOnPull(at address: String) -> Bool {
            guard project != nil, let home = pinnedAt, address.hasPrefix(home) else { return false }
            return address.dropFirst(home.count).first?.isNumber != true   // /pull/58 isn't /pull/585
        }
    }
    /// What fills a live folder: a project's open pull requests, or with none named those of every project that are
    /// the user's or wait for their review.
    struct Live: Codable, Equatable { var project: String? }
    struct Group: Codable, Equatable, Identifiable {
        let id: String
        var name: String, folded = false
        /// The colour the user gave it.
        var tint: Int?
        var live: Live?
    }
    var pages: [Page] = [], groups: [Group] = []
    /// What stands between the tiles and the line, as `shelf` last had it.
    var order: [String]?
    var front: String? {
        didSet {
            for id in [oldValue, front] where front != oldValue { index(id).map { pages[$0].seen = .now } }
        }
    }
    /// The tabs closed last, newest last, for Reopen Closed Tab.
    var closed: [Page] = []
    /// Two tabs shown side by side, and how much of the width the left one takes.
    struct Split: Codable, Equatable {
        var left: String, right: String, share = 0.5
    }
    var splits: [Split]?
    static let blank = "about:blank", mostClosed = 50

    subscript(id: String?) -> Page? { pages.first { $0.id == id } }
    func index(_ id: String?) -> Int? { pages.firstIndex { $0.id == id } }
    func group(_ id: String?) -> Group? { groups.first { $0.id == id } }

    /// The tabs with a place in the list: a folded folder shows only the one in front, with what is beside it, and the
    /// one that is dragged.
    var shown: [Page] { shown(with: nil) }
    func shown(with lifted: String?) -> [Page] {
        let lit = [front, lifted].compactMap { $0 }.flatMap(unit)
        return pages.filter { lit.contains($0.id) || group($0.group)?.folded != true }
    }

    /// Adds a tab: first under New Tab, or right after the tab its link is on and the others opened from there, in its
    /// group.
    @discardableResult
    mutating func open(_ address: String, from opener: String? = nil, inFront: Bool = true) -> String {
        var page = Page(id: UUID().uuidString, address: address, came: .now)
        var at = pages.firstIndex(where: \.loose) ?? pages.count
        if let opener, let index = index(opener) {
            page.opener = opener
            page.group = pages[index].group
            if !pages[index].pinned { at = (unit(opener).compactMap(self.index).max() ?? index) + 1 }
            while at < pages.count, pages[at].opener == opener { at += 1 }
        }
        pages.insert(page, at: at)
        if inFront || front == nil { front = page.id }
        tidy()
        return page.id
    }

    /// Closes a tab. From the one in front it goes back to the tab that opened it, else to the next one of its kind,
    /// else to the one seen last: never to a page nobody opened, which would load.
    mutating func close(_ id: String) {
        guard let index = index(id) else { return }
        let beside = unit(id).first { $0 != id }
        unsplit(id)
        let page = pages.remove(at: index)
        if page.address != Self.blank, page.project == nil || page.seen != nil {
            closed = Array((closed + [page]).suffix(Self.mostClosed))
        }
        if front == id {
            let loose = page.loose ? pages.indices.filter { pages[$0].loose } : []
            let near = (loose.first { $0 >= index } ?? loose.last).map { pages[$0].id }
            front = beside ?? self[page.opener]?.id ?? near ?? seenLast(but: id)
            if front == nil, !pages.isEmpty { open(Self.blank) }
        }
        tidy()
    }

    /// Lets go of the page of a tab that stays, and of the one beside it: both are back where they were pinned, and
    /// the tab seen before comes in front, or a new one.
    mutating func rest(_ id: String) {
        let unit = unit(id)
        if let front, unit.contains(front) {
            if let before = seenLast(but: id) { self.front = before } else { open(Self.blank) }
        }
        for index in pages.indices where unit.contains(pages[index].id) { pages[index].goHome() }
    }
    /// The tab seen last of those that aren't shown with `id`.
    func seenLast(but id: String) -> String? {
        let unit = unit(id)
        return pages.filter { !unit.contains($0.id) && $0.seen != nil }
            .max { ($0.seen ?? .now) < ($1.seen ?? .now) }?.id
    }

    /// Reopens a closed tab, the last one if none is named.
    mutating func reopen(_ id: String? = nil) {
        guard let at = id == nil ? closed.indices.last : closed.firstIndex(where: { $0.id == id }) else { return }
        var page = closed.remove(at: at)
        if page.group != nil, group(page.group) == nil { (page.group, page.pinnedAt) = (nil, nil) }
        pages.insert(page, at: page.loose ? pages.firstIndex(where: \.loose) ?? pages.count : pages.count)
        front = page.id
        tidy()
    }

    /// Closes the tabs not looked at since `date`, but for the one in front, those pinned, in a folder or side by side,
    /// and those `kept`. One that has no date yet gets today's.
    mutating func closeUnused(since date: Date, kept: Set<String>) {
        for index in pages.indices where pages[index].loose && pages[index].seen == nil && pages[index].came == nil {
            pages[index].came = .now
        }
        for page in pages where page.id != front && page.loose && split(page.id) == nil && !kept.contains(page.id) {
            if let last = page.seen ?? page.came, last < date { close(page.id) }
        }
    }

    mutating func change(group id: String, _ change: (inout Group) -> Void) {
        if let index = groups.firstIndex(where: { $0.id == id }) { change(&groups[index]) }
        tidy()
    }

    /// Adds a live folder, over the others.
    @discardableResult
    mutating func makeLive(_ name: String, from live: Live) -> String {
        let made = Group(id: UUID().uuidString, name: name, live: live)
        groups.append(made)
        place([made.id], at: 0)
        return made.id
    }

    /// Gives a live folder a tab for each pull request read, new ones first, and takes away those that closed. A tab
    /// whose page is `open` stays until it's let go of, and a project that couldn't be read keeps its tabs.
    mutating func fill(_ folder: String, with read: [LiveFolders.Read], open: Set<String>) {
        guard group(folder)?.live != nil else { return }
        let pulls = Dictionary(read.map { ($0.project, $0.pulls) }) { first, _ in first }
        pages.removeAll { page in
            guard page.group == folder, let project = page.project, page.id != front, !open.contains(page.id) else {
                return false
            }
            guard let now = pulls[project] else { return true }   // the project left Kelp
            return now?.contains { $0.url == page.pinnedAt } == false
        }
        var here = Set(pages.filter { $0.group == folder && $0.project != nil }.compactMap(\.pinnedAt))
        var at = pages.firstIndex { $0.group == folder } ?? pages.count
        for project in read {
            for pull in project.pulls ?? [] {
                if here.insert(pull.url).inserted {
                    let page = Page(
                        id: UUID().uuidString, address: pull.url, group: folder, pinnedAt: pull.url,
                        project: project.project)
                    pages.insert(page, at: at)
                    at += 1
                }
                for index in pages.indices
                where pages[index].pinnedAt == pull.url && pages[index].isOnPull(at: pages[index].address) {
                    pages[index].title = pull.title
                }
            }
        }
        tidy()
    }

    mutating func step(_ by: Int) {
        let row = shown
        guard let now = row.firstIndex(where: { $0.id == front }) else { return }
        front = row[(now + by + row.count) % row.count].id
    }

    /// The tabs that were opened, the one in front first and then from the one seen last. Of two side by side, one.
    var recent: [Page] {
        let seen = pages.filter { $0.id == front || $0.seen != nil }
            .sorted { $0.id == front || $1.id != front && ($0.seen ?? .distantPast) > ($1.seen ?? .distantPast) }
        var known: Set<String> = []
        return seen.filter { known.insert(unit($0.id)[0]).inserted }
    }

    /// ⌘1 to ⌘8 by place, ⌘9 the last, as other browsers have them.
    mutating func choose(_ number: Int) {
        let row = shown
        if number == 9 { front = row.last?.id ?? front } else if number <= row.count { front = row[number - 1].id }
    }

    /// Puts a chat or a note beside a tab. Two shown side by side have one between them.
    mutating func set(beside uri: String?, on id: String) {
        let pair = unit(id)
        for index in pages.indices where pair.contains(pages[index].id) {
            pages[index].beside = pages[index].id == id ? uri : nil
        }
    }
}
