// The browser's tabs as data: which there are, their folders, and which is in front (where each stands:
// PlaceTabs+Order.swift).
import Foundation
import WorkbenchKit

struct PlaceTabs: Codable, Equatable {
    struct Page: Codable, Hashable, Identifiable {
        let id: String
        var address: String, title = ""
        /// What the user calls it, in place of its page's title.
        var name: String?
        /// Pinned as its icon alone, over the list.
        var tile = false
        var group: String?
        /// The tab a link opened this one from.
        var opener: String?
        /// The chat whose link brought it in front, which is back once it closes.
        var chat: Chat?
        /// The same tab, while this one stands in its place among those shown together (`swap`).
        var instead: String?
        /// Where it was pinned or put in a folder, or the pull request or article a live folder has it for. Closed, the
        /// tab goes back there.
        var pinnedAt: String?
        /// The project whose pull request it stands for in a live folder, or the address of the feed its article is in.
        var project: String?
        /// The note shown beside it, by the address it has as one of the shell's tabs.
        var beside: String?
        /// The file of that note.
        var note: String? { beside.flatMap { TabURI.scheme($0) == "file" ? TabURI.filePath($0).path : nil } }
        /// When it was last in front, or nil: never, or its page was let go of.
        var seen: Date?
        /// When it opened, for closing those left unused.
        var came: Date?
        /// Whether it was in front while its folder was folded: it shows under it until its page is let go of.
        var out: Bool?
        /// Where it stood among the tabs of its kind, and beside which, and when it closed.
        var at: Int?, half: Split?, left: Date?

        /// `tile` was kept as `pinned` when every pinned tab was one.
        enum CodingKeys: String, CodingKey {
            case id, address, title, name, tile = "pinned", group, opener, chat, instead, pinnedAt, project, beside,
                seen,
                came, out, at, half, left
        }

        /// Whether closing it only lets go of its page: it's pinned, or kept in a folder.
        var stays: Bool { tile || pinnedAt != nil }
        /// Whether it's pinned on its own, as a tile or a row, and not in a folder.
        var pinned: Bool { stays && group == nil }
        /// Whether it stands under the line, with the tabs that close by themselves.
        var loose: Bool { !stays && group == nil }
        /// Whether it is on its pull request or article, or on a part of it (a pull request's files, its commits).
        func isOnPull(at address: String) -> Bool {
            guard project != nil, let home = pinnedAt, address.hasPrefix(home) else { return false }
            return address.dropFirst(home.count).first?.isNumber != true   // /pull/58 isn't /pull/585
        }
    }
    /// Where a link stood in a chat. `before`: the tab that was in front beside the chat, or nil when the chat had the
    /// window to itself.
    struct Chat: Codable, Hashable {
        let session: String
        var before: String?
    }
    /// What fills a live folder: a project's open pull requests, or with none named those of every project that are
    /// the user's or wait for their review. Or the open issues, those of every project assigned to the user. Or a
    /// site's news.
    struct Live: Codable, Equatable {
        var project: String?, feed: Feed.Source?
        var issues: Bool?
    }
    struct Group: Codable, Equatable, Identifiable {
        let id: String
        var name: String, folded = false
        /// The colour the user gave it.
        var tint: Int?
        var live: Live?
        /// The project whose agents can read its pages (ProjectPages.swift).
        var given: String?
    }
    var pages: [Page] = [], groups: [Group] = []
    /// What stands between the tiles and the line, as `shelf` last had it.
    var order: [String]?
    var front: String? {
        didSet {
            for id in [oldValue, front] where front != oldValue { index(id).map { pages[$0].seen = .now } }
            if group(self[front]?.group)?.folded == true { index(front).map { pages[$0].out = true } }
        }
    }
    /// The tabs and the folders closed last, newest last, for Reopen Closed Tab.
    var closed: [Page] = [], closedFolders: [ClosedFolder]?
    var splits: [Split]?
    static let blank = "about:blank", mostClosed = 50

    /// The empty tab under the line, whose row New Tab is. A window that a page opened without an address isn't empty,
    /// and one more empty tab has a row of its own.
    var new: Page? {
        pages.first {
            $0.address == Self.blank && $0.loose && $0.opener == nil && $0.name == nil && $0.title.isEmpty
                && split($0.id) == nil
        }
    }
    func isNew(_ page: Page) -> Bool { page.address == Self.blank && page.id == new?.id }

    subscript(id: String?) -> Page? { pages.first { $0.id == id } }
    func index(_ id: String?) -> Int? { pages.firstIndex { $0.id == id } }
    func group(_ id: String?) -> Group? { groups.first { $0.id == id } }

    /// The tabs with a place in the list: a folded folder shows only those it has out, the one in front with what is
    /// beside it, and the one that is dragged.
    var shown: [Page] { shown(with: nil) }
    func shown(with lifted: String?) -> [Page] {
        let lit = [front, lifted].compactMap { $0 }.flatMap(unit)
        return pages.filter { page in
            lit.contains(page.id) || group(page.group)?.folded != true
                || unit(page.id).contains { self[$0]?.out == true }
        }
    }

    /// Adds a tab: first under New Tab, or right after the loose tab its link is on and the others opened from there.
    /// One opened from a tab that is kept is a loose one too, so a folder has only what was put in it.
    @discardableResult
    mutating func open(_ address: String, from opener: String? = nil, inFront: Bool = true) -> String {
        var page = Page(id: UUID().uuidString, address: address, came: .now)
        var at = pages.firstIndex(where: \.loose) ?? pages.count
        if let opener, let index = index(opener) {
            page.opener = opener
            if pages[index].loose { at = (unit(opener).compactMap(self.index).max() ?? index) + 1 }
            while at < pages.count, pages[at].opener == opener { at += 1 }
        }
        pages.insert(page, at: at)
        if inFront || front == nil { front = page.id }
        tidy()
        return page.id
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

    /// Gives a live folder a tab for each pull request or issue read, new ones first, and takes away those that closed.
    /// A tab whose page is `open` stays until it's let go of, and a project that couldn't be read keeps its tabs.
    mutating func fill(_ folder: String, with read: [LiveFolders.Read], open: Set<String>) {
        fill(folder, read.map { ($0.project, $0.items) }, open: open)
    }
    /// Gives a folder of news its newest articles, without those the user closed. One they looked at or named stays
    /// until they put it away.
    mutating func fill(_ folder: String, with feed: Feed, open: Set<String>) {
        guard let index = groups.firstIndex(where: { $0.id == folder }), let source = groups[index].live?.feed else {
            return
        }
        let gone = Set(source.gone ?? []), most = source.most ?? Feed.Source.usual
        let left = feed.items.filter { !gone.contains($0.address) }.prefix(most)
        let theirs = pages.filter { $0.group == folder && ($0.seen != nil || $0.name != nil) }.map(\.id)
        fill(folder, [(source.url, Array(left))], open: open.union(theirs))
        // As the feed has them, and those that left it under the rest.
        let spots = Dictionary(feed.items.enumerated().map { ($1.address, $0) }) { first, _ in first }
        func spot(_ page: Page) -> Int { page.pinnedAt.flatMap { spots[$0] } ?? .max }
        let news = pages.indices.filter { pages[$0].group == folder }
        for (index, page) in zip(news, news.map { pages[$0] }.sorted { spot($0) < spot($1) }) { pages[index] = page }
    }
    private mutating func fill(_ folder: String, _ read: [(project: String, items: [Feed.Item]?)], open: Set<String>) {
        guard group(folder)?.live != nil else { return }
        let items = Dictionary(read) { first, _ in first }
        pages.removeAll { page in
            guard page.group == folder, let project = page.project, page.id != front, !open.contains(page.id) else {
                return false
            }
            guard let now = items[project] else { return true }   // the project left Kelp
            return now?.contains { $0.address == page.pinnedAt } == false
        }
        var here = Set(pages.filter { $0.group == folder && $0.project != nil }.compactMap(\.pinnedAt))
        var at = pages.firstIndex { $0.group == folder } ?? pages.count
        for project in read {
            for item in project.items ?? [] {
                if here.insert(item.address).inserted {
                    let page = Page(
                        id: UUID().uuidString, address: item.address, title: item.title, group: folder,
                        pinnedAt: item.address,
                        project: project.project)
                    pages.insert(page, at: at)
                    at += 1
                }
                for index in pages.indices
                where !item.title.isEmpty && pages[index].pinnedAt == item.address
                    && pages[index].isOnPull(at: pages[index].address)
                {
                    pages[index].title = item.title
                }
            }
        }
        tidy()
    }

    /// Gives a tab a name of the user's, or with none its page's title again.
    mutating func name(_ id: String, _ name: String) {
        if let index = index(id) { pages[index].name = name.isEmpty ? nil : String(name.prefix(200)) }
    }

    mutating func step(_ by: Int) {
        let row = shown
        guard let now = row.firstIndex(where: { $0.id == front }) else { return }
        front = row[(now + by + row.count) % row.count].id
    }

    /// The tabs that were opened, the one in front first and then from the one seen last. Of those shown together, one.
    var recent: [Page] {
        let seen = pages.filter { $0.id == front || $0.seen != nil }
            .sorted { $0.id == front || $1.id != front && ($0.seen ?? .distantPast) > ($1.seen ?? .distantPast) }
        var known: Set<String> = []
        return seen.filter { known.insert(unit($0.id)[0]).inserted }
    }

    /// ⌘1 to ⌘8 by place, ⌘9 the last, as other browsers have them.
    mutating func choose(_ number: Int) {
        let row = shown.filter { !isNew($0) }
        if number == 9 { front = row.last?.id ?? front } else if number <= row.count { front = row[number - 1].id }
    }

    /// Puts a note beside a tab. Two shown side by side have one between them.
    mutating func set(beside uri: String?, on id: String) {
        let pair = unit(id)
        for index in pages.indices where pair.contains(pages[index].id) {
            pages[index].beside = pages[index].id == id ? uri : nil
        }
    }
}
