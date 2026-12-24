// The browser's tabs as data: their order, pinned ones first, their groups, and which is in front.
import Foundation

struct PlaceTabs: Codable, Equatable {
    struct Page: Codable, Hashable, Identifiable {
        let id: String
        var address: String, title = "", pinned = false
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
        /// When it was last in front, for closing those left unused.
        var seen: Date?

        /// Whether closing it only lets go of its page: it's pinned, or kept in a folder.
        var stays: Bool { pinned || pinnedAt != nil }
        /// Keeps it in a folder, or in none.
        mutating func keep(in folder: String?) {
            guard folder != group else { return }
            (group, project) = (folder, nil)
            if !pinned { pinnedAt = folder == nil || address == PlaceTabs.blank ? nil : address }
        }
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
        var name: String, color = 0, folded = false
        var live: Live?
    }
    var pages: [Page] = [], groups: [Group] = []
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
    static let blank = "about:blank", colors = 7, mostClosed = 50

    subscript(id: String?) -> Page? { pages.first { $0.id == id } }
    /// The tab right after another.
    func after(_ id: String) -> String? {
        index(id).flatMap { pages.indices.contains($0 + 1) ? pages[$0 + 1].id : nil }
    }
    private func index(_ id: String?) -> Int? { pages.firstIndex { $0.id == id } }
    func group(_ id: String?) -> Group? { groups.first { $0.id == id } }

    /// The tabs with a place in the strip: a folded group shows only the one in front.
    var shown: [Page] { pages.filter { $0.id == front || group($0.group)?.folded != true } }

    /// Adds a tab: first under New Tab, or right after the tab its link is on and the others opened from there, in its
    /// group.
    @discardableResult
    mutating func open(_ address: String, from opener: String? = nil, inFront: Bool = true) -> String {
        var page = Page(id: UUID().uuidString, address: address, seen: .now)
        var at = pages.firstIndex { !stands($0) } ?? pages.count
        if let index = index(opener) {
            page.opener = opener
            page.group = pages[index].group
            if !pages[index].pinned { at = index + 1 }
            while at < pages.count, pages[at].opener == opener { at += 1 }
        }
        pages.insert(page, at: at)
        if inFront || front == nil { front = page.id }
        return page.id
    }

    /// Closes a tab. From the one in front it goes back to the tab that opened it, else to the next one of its kind,
    /// else to the one seen last: never to a page nobody opened, which would load.
    mutating func close(_ id: String) {
        guard let index = index(id) else { return }
        let beside = split(id).map { $0.left == id ? $0.right : $0.left }
        let page = pages.remove(at: index)
        if page.address != Self.blank, page.project == nil || page.seen != nil {
            closed = Array((closed + [page]).suffix(Self.mostClosed))
        }
        if front == id {
            let loose = stands(page) ? [] : pages.indices.filter { !stands(pages[$0]) }
            let near = (loose.first { $0 >= index } ?? loose.last).map { pages[$0].id }
            front = beside ?? self[page.opener]?.id ?? near ?? seenLast(but: id)
            if front == nil, !pages.isEmpty { open(Self.blank) }
        }
        tidy()
    }

    /// Closes the page of a tab that stays, at the address it was pinned with, and the one seen before it
    /// comes in front, or a new one.
    mutating func rest(_ id: String) {
        guard let index = index(id) else { return }
        if let address = pages[index].pinnedAt { pages[index].address = address }
        unsplit(id)
        guard front == id else { return }
        if let before = seenLast(but: id) { front = before } else { open(Self.blank) }
    }
    private func seenLast(but id: String) -> String? {
        pages.filter { $0.id != id && $0.seen != nil }.max { ($0.seen ?? .now) < ($1.seen ?? .now) }?.id
    }
    /// Whether a tab has a place over the loose ones, among the pinned or in a folder.
    private func stands(_ page: Page) -> Bool { page.pinned || page.group != nil }

    /// Reopens a closed tab, the last one if none is named.
    mutating func reopen(_ id: String? = nil) {
        guard let at = id == nil ? closed.indices.last : closed.firstIndex(where: { $0.id == id }) else { return }
        var page = closed.remove(at: at)
        if group(page.group) == nil { page.group = nil }
        let last = pages.lastIndex { page.pinned ? $0.pinned : page.group != nil && $0.group == page.group }
        let first = page.pinned ? 0 : pages.firstIndex { !stands($0) } ?? pages.count
        pages.insert(page, at: last.map { $0 + 1 } ?? first)
        front = page.id
        tidy()
    }

    /// Closes the tabs not looked at since `date`, but for the one in front, those pinned, in a folder or side by side,
    /// and those `kept`. One that has no date yet gets today's.
    mutating func closeUnused(since date: Date, kept: Set<String>) {
        for index in pages.indices where pages[index].seen == nil && !stands(pages[index]) { pages[index].seen = .now }
        for page in pages
        where page.id != front && !page.pinned && page.group == nil && split(page.id) == nil && !kept.contains(page.id)
        {
            if let seen = page.seen, seen < date { close(page.id) }
        }
    }

    /// Moves a tab to a place in `pages`. Between two tabs of a group it joins them, and away from its group's tabs it
    /// leaves it. A pinned tab stays among the pinned.
    mutating func move(_ id: String, to place: Int) {
        guard let from = index(id) else { return }
        var page = pages.remove(at: from)
        let pins = pages.filter(\.pinned).count
        let at = page.pinned ? min(max(place, 0), pins) : min(max(place, pins), pages.count)
        if !page.pinned {
            let before = at > 0 ? pages[at - 1].group : nil, after = at < pages.count ? pages[at].group : nil
            if before != nil, before == after {
                page.keep(in: before)
            } else if page.group != before, page.group != after {
                page.keep(in: nil)
            }
        }
        pages.insert(page, at: at)
        tidy()
    }

    mutating func pin(_ id: String, _ on: Bool) {
        guard let from = index(id), pages[from].pinned != on else { return }
        var page = pages.remove(at: from)
        (page.pinned, page.group, page.pinnedAt) = (on, nil, on ? page.address : nil)
        pages.insert(page, at: pages.filter(\.pinned).count)
        tidy()
    }

    /// Puts a tab at the end of a group, in a new one with `name`, or in none (right after its old group).
    mutating func put(_ id: String, in group: String?) {
        guard let from = index(id), pages[from].group != group else { return }
        var page = pages.remove(at: from)
        let last = pages.lastIndex { $0.group != nil && $0.group == group ?? page.group }
        page.pinned = false
        page.keep(in: group)
        pages.insert(page, at: last.map { $0 + 1 } ?? max(from, pages.filter(\.pinned).count))
        tidy()
    }

    mutating func makeGroup(_ name: String, with id: String) {
        let used = Set(groups.map(\.color))
        let made = Group(
            id: UUID().uuidString, name: name,
            color: (0..<Self.colors).first { !used.contains($0) } ?? groups.count % Self.colors)
        groups.append(made)
        put(id, in: made.id)
    }

    mutating func change(group id: String, _ change: (inout Group) -> Void) {
        if let index = groups.firstIndex(where: { $0.id == id }) { change(&groups[index]) }
        tidy()
    }

    /// Adds a live folder, over the others.
    @discardableResult
    mutating func makeLive(_ name: String, from live: Live) -> String {
        let made = Group(id: UUID().uuidString, name: name, color: groups.count % Self.colors, live: live)
        groups.append(made)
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
        var at = pages.firstIndex { $0.group == folder } ?? pages.filter(\.pinned).count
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

    mutating func ungroup(_ id: String) {
        for index in pages.indices where pages[index].group == id { pages[index].group = nil }
        groups.removeAll { $0.id == id }
        tidy()
    }

    mutating func step(_ by: Int) {
        let row = shown
        guard let now = row.firstIndex(where: { $0.id == front }) else { return }
        front = row[(now + by + row.count) % row.count].id
    }

    /// ⌘1 to ⌘8 by place, ⌘9 the last, as other browsers have them.
    mutating func choose(_ number: Int) {
        let row = shown
        if number == 9 { front = row.last?.id ?? front } else if number <= row.count { front = row[number - 1].id }
    }

    func split(_ id: String?) -> Split? { splits?.first { $0.left == id || $0.right == id } }

    /// Shows `other` beside `id`, at its right or its left. Each leaves the split it was in.
    mutating func split(_ id: String, with other: String, right: Bool = true) {
        guard id != other, let one = self[id], let two = self[other] else { return }
        unsplit(id)
        unsplit(other)
        splits = (splits ?? []) + [right ? Split(left: id, right: other) : Split(left: other, right: id)]
        guard !one.stays, !two.stays, var page = index(other).map({ pages.remove(at: $0) }) else { return }
        page.group = one.group
        index(id).map { pages.insert(page, at: right ? $0 + 1 : $0) }
        tidy()
    }
    /// Puts a chat or a note beside a tab. Two shown side by side have one between them.
    mutating func set(beside uri: String?, on id: String) {
        let pair = split(id).map { [$0.left, $0.right] } ?? [id]
        for index in pages.indices where pair.contains(pages[index].id) {
            pages[index].beside = pages[index].id == id ? uri : nil
        }
    }
    mutating func unsplit(_ id: String) { splits?.removeAll { $0.left == id || $0.right == id } }
    mutating func share(_ id: String, _ share: Double) {
        guard let at = splits?.firstIndex(where: { $0.left == id || $0.right == id }) else { return }
        splits?[at].share = min(max(share, 0.2), 0.8)
    }

    /// A group without tabs goes, but for a live one, and so does a split without both of its own. A pull request's tab
    /// that left its folder is a tab like any other. The pinned come first, then the folders, then the rest.
    mutating func tidy() {
        pages =
            pages.filter(\.pinned) + pages.filter { !$0.pinned && $0.group != nil }
            + pages.filter { !$0.pinned && $0.group == nil }
        let here = Set(pages.map(\.id))
        splits?.removeAll { !here.contains($0.left) || !here.contains($0.right) }
        let used = Set(pages.compactMap(\.group))
        groups.removeAll { !used.contains($0.id) && $0.live == nil }
        for index in pages.indices where pages[index].project != nil && group(pages[index].group)?.live == nil {
            pages[index].project = nil
            if !pages[index].pinned { pages[index].pinnedAt = nil }
        }
        for index in pages.indices where pages[index].group == nil && !pages[index].pinned {
            pages[index].pinnedAt = nil
        }
    }
}
