// Closing the browser's tabs and folders, and bringing them back. A tab that is kept, pinned or in a folder, is let go
// of first (`rest`): its page goes and it stands where it was pinned.
import Foundation

extension PlaceTabs {
    /// A folder that was closed, with its tabs and where it stood.
    struct ClosedFolder: Codable, Equatable {
        let folder: Group, at: Int
        var pages: [Page]
        let splits: [Split]
        var left: Date
    }

    /// Closes a tab. The one it stood in for is back in its place. From the one in front it goes there, to one beside
    /// it, or to the tab that opened it, else to the next one of its kind, else to the one seen last: never to a page
    /// nobody opened, which would load.
    mutating func close(_ id: String) { close([id]) }
    /// Closes several, which Reopen Closed Tab brings back together. The one in front goes last, so that none of them
    /// comes there after it.
    mutating func close(_ ids: [String]) {
        let now = Date.now
        for id in ids.filter({ $0 != front }) + ids.filter({ $0 == front }) {
            close(id, at: now, most: max(Self.mostClosed, ids.count))
        }
    }
    /// Closes those that another Mac closed, at the times it did.
    /// Limit: all are among the closed ones, but the next tab closed here leaves only the last `mostClosed`, as ever.
    mutating func close(_ gone: [String: Date]) {
        for (id, when) in gone.sorted(by: { $0.key < $1.key }) { close(id, at: when, most: closed.count + 1) }
        sortClosed()
    }
    /// The one closed last goes last, or the wrong ones are forgotten first.
    private mutating func sortClosed() {
        closed.sort { ($0.left ?? .distantPast) < ($1.left ?? .distantPast) }
        closedFolders?.sort { $0.left < $1.left }
    }
    private mutating func close(_ id: String, at now: Date, most: Int) {
        guard var page = self[id], let index = index(id) else { return }
        let waiting = waiting(for: id), beside = waiting ?? unit(id).first { $0 != id }
        let news = groups.firstIndex { $0.id == page.group && $0.live?.feed != nil }
        if let news, let article = page.pinnedAt {   // it doesn't come back with the next reading
            let gone = groups[news].live?.feed?.gone ?? []
            groups[news].live?.feed?.gone = (gone + [article]).suffix(Feed.Source.mostGone)
        }
        (page.at, page.half, page.left) = (place(of: page), split(id), now)
        if let waiting { split(id, takenBy: waiting) } else { unsplit(id) }
        pages.removeAll { $0.id == id }
        if page.address != Self.blank, page.project == nil || page.seen != nil || news != nil {
            closed = Array((closed + [page]).suffix(most))
        }
        if front == id {
            let loose = page.loose ? pages.indices.filter { pages[$0].loose } : []
            let near = (loose.first { $0 >= index } ?? loose.last).map { pages[$0].id }
            front = beside ?? self[page.opener]?.id ?? near ?? seenLast(but: [id])
            if front == nil, !pages.isEmpty { open(Self.blank) }
        }
        tidy()
    }
    /// Where a tab stands among those of its kind: the tiles, what is over the line, its folder's, or the loose ones.
    private func place(of page: Page) -> Int? {
        let lead = unit(page.id)[0], behind = lead == page.id ? 0 : 1
        let like = leads { $0.tile == page.tile && $0.group == page.group && $0.stays == page.stays }.map(\.id)
        let kind = page.pinned && !page.tile ? shelf : like
        return kind.firstIndex(of: lead).map { $0 + behind }
    }

    /// Closes a folder with the tabs in it, or as another Mac did, at the time it did.
    mutating func close(folder id: String, at when: Date? = nil) {
        guard var gone = take(folder: id) else { return }
        gone.left = when ?? gone.left
        closedFolders = Array(((closedFolders ?? []) + [gone]).suffix(when == nil ? 10 : .max))
        if when != nil { sortClosed() }
    }
    /// Takes a folder out of the list with the tabs in it.
    mutating func take(folder id: String) -> ClosedFolder? {
        guard let folder = group(id), let at = shelf.firstIndex(of: id) else { return nil }
        var inside = pages.filter { $0.group == id }
        let ids = inside.map(\.id)
        for index in inside.indices { inside[index].out = nil }
        let gone = ClosedFolder(
            folder: folder, at: at, pages: inside, splits: splits?.filter { ids.contains($0.lead) } ?? [], left: .now)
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

    /// Closes the empty tabs that show nothing beside them, once there is another.
    mutating func closeBlank() {
        let blank = pages.filter { $0.address == Self.blank && $0.beside == nil && $0.loose }.map(\.id)
        if blank.count < pages.count { close(blank) }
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

    /// Takes from the closed ones what is in the list again, or Reopen Closed Tab would make a second one. What closed
    /// with a folder that is back without it is closed by itself, but for articles, which the folder gets again.
    mutating func forget(_ back: Set<String>) {
        closed.removeAll { back.contains($0.id) }
        closedFolders = closedFolders?.compactMap { folder in
            var rest = folder
            rest.pages.removeAll { back.contains($0.id) }
            guard back.contains(folder.folder.id) else { return rest }
            closed += rest.pages.filter { $0.project == nil }.map { page in
                var page = page
                page.left = folder.left
                return page
            }
            return nil
        }
        sortClosed()
    }

    /// The ids of the closed tabs and folders, the last one first.
    var closedLast: [String] {
        let tabs = closed.map { ($0.id, $0.left ?? .distantPast) }
        let folders = (closedFolders ?? []).map { ($0.folder.id, $0.left) }
        return (tabs + folders).enumerated().sorted { ($0.element.1, $0.offset) > ($1.element.1, $1.offset) }
            .map(\.element.0)
    }

    /// Brings back what closed last: a tab, or several that closed together, or a folder.
    mutating func reopen() {
        let last = closedLast, when = closed.first { $0.id == last.first }?.left
        let together = closed.filter { $0.left != nil && $0.left == when }.map(\.id)
        reopen(last.filter { $0 == last.first || together.contains($0) })
    }
    mutating func reopen(_ id: String) { reopen([id]) }
    /// Brings back closed tabs and folders, the one closed last first, so each finds its place. That one was in front,
    /// if any was, and is again.
    mutating func reopen(_ ids: [String], inFront: Bool = true) {
        let back = closedLast.filter(ids.contains)
        for id in back { restore(id) }
        if inFront { front = back.first { self[$0] != nil } ?? front }
        tidy()
    }
    private mutating func restore(_ id: String) {
        if let at = closedFolders?.firstIndex(where: { $0.folder.id == id }) {
            let gone = closedFolders?.remove(at: at)
            return gone.map { bring($0, at: $0.at) } ?? ()
        }
        guard let index = closed.firstIndex(where: { $0.id == id }) else { return }
        var page = closed.remove(at: index)
        let at = page.at ?? (page.loose ? 0 : Spot.last), half = page.half
        (page.at, page.half, page.left) = (nil, nil, nil)
        if page.group != nil, group(page.group) == nil { (page.group, page.pinnedAt) = (nil, nil) }
        if let folder = groups.firstIndex(where: { $0.id == page.group }) {
            groups[folder].live?.feed?.gone?.removeAll { $0 == page.pinnedAt }
        }
        pages.append(page)
        let kept = page.tile ? Spot.tile(at) : page.group.map { .folder($0, at) } ?? .shelf(at)
        move(id, to: page.loose ? .loose(at) : kept)
        if let half { rejoin(id, half) }
    }

    /// Closes the tabs not looked at since `date`, but for the one in front, those pinned, in a folder or side by side,
    /// and those `kept`. One that has no date yet gets today's.
    mutating func closeUnused(since date: Date, kept: Set<String>) {
        for index in pages.indices where pages[index].loose && pages[index].seen == nil && pages[index].came == nil {
            pages[index].came = .now
        }
        let unused = pages.filter { page in
            page.id != front && page.loose && split(page.id) == nil && !kept.contains(page.id)
                && (page.seen ?? page.came).map { $0 < date } == true
        }
        close(unused.map(\.id))
    }
}
