// Closing the browser's tabs and folders, and bringing them back. A tab that is kept, pinned or in a folder, is let go
// of first (`rest`): its page goes and it stands where it was pinned.
import Foundation

extension PlaceTabs {
    /// A folder that was closed, with its tabs and where it stood.
    struct ClosedFolder: Codable, Equatable {
        let folder: Group, at: Int, pages: [Page], splits: [Split], left: Date
    }

    /// Closes a tab. From the one in front it goes back to the tab that opened it, else to the next one of its kind,
    /// else to the one seen last: never to a page nobody opened, which would load.
    mutating func close(_ id: String) {
        guard var page = self[id], let index = index(id) else { return }
        let beside = unit(id).first { $0 != id }
        (page.at, page.left) = (place(of: page), .now)
        unsplit(id)
        pages.removeAll { $0.id == id }
        if page.address != Self.blank, page.project == nil || page.seen != nil {
            closed = Array((closed + [page]).suffix(Self.mostClosed))
        }
        if front == id {
            let loose = page.loose ? pages.indices.filter { pages[$0].loose } : []
            let near = (loose.first { $0 >= index } ?? loose.last).map { pages[$0].id }
            front = beside ?? self[page.opener]?.id ?? near ?? seenLast(but: [id])
            if front == nil, !pages.isEmpty { open(Self.blank) }
        }
        tidy()
    }
    /// Where a kept tab stands among those of its kind: the tiles, what is over the line, or its folder's.
    private func place(of page: Page) -> Int? {
        let lead = unit(page.id)[0], behind = lead == page.id ? 0 : 1
        let kind =
            page.pinned && !page.tile ? shelf : leads { $0.tile == page.tile && $0.group == page.group }.map(\.id)
        return page.stays ? kind.firstIndex(of: lead).map { $0 + behind } : nil
    }

    /// Closes a folder with the tabs in it.
    mutating func close(folder id: String) {
        guard let gone = take(folder: id) else { return }
        closedFolders = Array(((closedFolders ?? []) + [gone]).suffix(10))
    }
    /// Takes a folder out of the list with the tabs in it.
    mutating func take(folder id: String) -> ClosedFolder? {
        guard let folder = group(id), let at = shelf.firstIndex(of: id) else { return nil }
        var inside = pages.filter { $0.group == id }
        let ids = inside.map(\.id)
        for index in inside.indices { inside[index].out = nil }
        let gone = ClosedFolder(
            folder: folder, at: at, pages: inside, splits: splits?.filter { ids.contains($0.left) } ?? [], left: .now)
        if let front, ids.contains(front) { self.front = seenLast(but: ids) }
        pages.removeAll { $0.group == id }
        groups.removeAll { $0.id == id }
        if front == nil { open(Self.blank) }
        tidy()
        return gone
    }
    mutating func bring(_ gone: ClosedFolder, at: Int) {
        groups.append(gone.folder)
        pages += gone.pages
        splits = (splits ?? []) + gone.splits
        place([gone.folder.id], at: at)
        tidy()
    }

    /// Lets go of the pages of tabs that stay, and of those beside them: all are back where they were pinned, and the
    /// tab seen before comes in front, or a new one.
    mutating func rest(_ ids: [String]) {
        let all = ids.flatMap(unit)
        if let front, all.contains(front) {
            if let before = seenLast(but: all) { self.front = before } else { open(Self.blank) }
        }
        for index in pages.indices where all.contains(pages[index].id) { pages[index].goHome() }
    }
    mutating func rest(_ id: String) { rest([id]) }

    /// The tab seen last of those that aren't shown with any of `ids`.
    func seenLast(but ids: [String]) -> String? {
        let all = ids.flatMap(unit)
        return pages.filter { !all.contains($0.id) && $0.seen != nil }
            .max { ($0.seen ?? .now) < ($1.seen ?? .now) }?.id
    }

    // MARK: reopening

    /// The ids of the closed tabs and folders, the last one first.
    var closedLast: [String] {
        let tabs = closed.map { ($0.id, $0.left ?? .distantPast) }
        let folders = (closedFolders ?? []).map { ($0.folder.id, $0.left) }
        return (tabs + folders).enumerated().sorted { ($0.element.1, $0.offset) > ($1.element.1, $1.offset) }
            .map(\.element.0)
    }

    /// Brings back a closed tab, or a folder with its tabs, where it stood. The last one if none is named.
    mutating func reopen(_ id: String? = nil) {
        guard let id = id ?? closedLast.first else { return }
        if let at = closedFolders?.firstIndex(where: { $0.folder.id == id }) {
            let gone = closedFolders?.remove(at: at)
            return gone.map { bring($0, at: $0.at) } ?? ()
        }
        guard let index = closed.firstIndex(where: { $0.id == id }) else { return }
        var page = closed.remove(at: index)
        let at = page.at ?? Spot.last
        (page.at, page.left) = (nil, nil)
        if page.group != nil, group(page.group) == nil { (page.group, page.pinnedAt) = (nil, nil) }
        pages.insert(page, at: page.loose ? pages.firstIndex(where: \.loose) ?? pages.count : pages.count)
        if page.stays { move(id, to: page.tile ? .tile(at) : page.group.map { .folder($0, at) } ?? .shelf(at)) }
        front = id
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
}
