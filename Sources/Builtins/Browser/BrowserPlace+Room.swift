// Which of the pages shown together stand open: as many as the window has room for, and those used last. A page is used
// by a click, a key or scrolling in it, and by coming in front. Pointing at one changes nothing.
import AppKit
import DesignKit
import KelpKit

extension BrowserPlace {
    /// What the pages in sight ask of the window. A note asks for its usual width: one pulled wider or narrower doesn't
    /// move the wall.
    var asks: (pages: Int, columns: Int, note: CGFloat) {
        let split = shownTab.flatMap(tabs.split)
        let note = beside.wanted == nil ? 0 : PlaceBeside.usual + Metrics.gapWide
        return (split?.all.count ?? 1, split?.columns.count ?? 1, note)
    }
    /// Asks the window for room again once other pages are in sight, or fewer, or a note came beside them.
    func askRoom() {
        let now = asks
        guard now != asked else { return }
        asked = now
        app.workbench.pagesChanged()
    }

    /// Notes that a page was used just now.
    func use(_ id: String) { used[id] = .now }
    /// What a chat's page goes by here: it's none of the tabs.
    static let chatPage = ""
    /// When a page was used last. Of those not used since Kelp started: when they were in front.
    func lastUse(_ id: String) -> Date { used[id] ?? tabs[id]?.seen ?? .distantPast }
    /// The same pages, the one used last first.
    func byUse(_ ids: [String]) -> [String] { ids.sorted { lastUse($0) > lastUse($1) } }

    var spots: [(id: String, place: NSRect)] {
        let all = zip(pages.pages, pages.spots).map { (id: id(of: $0) ?? Self.chatPage, place: $1) }
        let front = shownTab ?? Self.chatPage
        return all.filter { $0.id == front } + all.filter { $0.id != front }
    }

    /// The columns of a split that stand open. nil: all of them.
    func opens(_ split: PlaceTabs.Split) -> Set<Int>? {
        guard room.open < split.columns.count else { return nil }
        func open() -> Set<Int> {
            let last = split.columns.map { $0.cells.map { lastUse($0.tab) }.max() ?? .distantPast }
            return Set(split.columns.indices.sorted { last[$0] > last[$1] }.prefix(max(room.open, 1)))
        }
        // The one in front stands open, even if the user has only scrolled in others since. It counts as used then, or
        // a click in another open one would fold it.
        if let front = tabs.front, let at = split.columns.firstIndex(where: { $0.cells.contains { $0.tab == front } }),
            !open().contains(at)
        {
            use(front)
        }
        return open()
    }

    /// The pages shown together now, unless one of them has the window to itself.
    var row: PlaceTabs.Split? { guest == nil && !room.isZoomed ? tabs.split(tabs.front) : nil }

    /// All that stands together with the page in front, a note too. A chat's page stands alone.
    var together: [String] {
        shownTab.map { tabs.unit($0) + [beside.wanted].compactMap(\.self) } ?? []
    }

    /// Follows what the window gives the pages: one of them alone, or as many open as there is room for.
    func follow(from old: PageRoom) {
        if room.isZoomed != old.isZoomed {
            zoomed = together
            showFront()
        }
        fold()
    }
    /// Folds the pages there is no room for now, and opens those there is room for again.
    func fold() {
        pages.fold(to: row.flatMap(opens), pull: room.pull)
        followSight()
    }
    /// Leaves a page alone in the window, or puts back all that was there.
    func toggleZoom(_ tab: BrowserTab) {
        if !room.isZoomed, let id = id(of: tab) { tabs.front = id }
        app.workbench.toggleZoom(page: true)
    }
    /// A video the user watched goes on over the window once its page is out of sight, and comes back with it.
    func followSight() {
        let now = pages.inSight
        for page in inSight where !now.contains(where: { $0 === page }) && id(of: page) != nil {
            page.floatWatched(true)
        }
        for page in now where !inSight.contains(where: { $0 === page }) { page.floatWatched(false) }
        inSight = now
    }

    /// What stands in a folded page's place: its row of the list, upright on a card.
    func strip(for tab: BrowserTab) -> NSView {
        let strip = PlaceTab(), card = app.workbench.placeCard()
        strip.isUpright = true
        let id = { [weak self, weak tab] in tab.flatMap { self?.id(of: $0) } }
        strip.onClick = { [weak self] in id().map { self?.come($0) } }
        strip.onClose = { [weak self] in id().map { self?.finish($0) } }
        strip.onSound = { [weak tab] in tab?.toggleSound() }
        strip.items = { [weak self] in id().flatMap { self?.side.menu(for: $0) } }
        track(owner: strip) { [weak self, weak tab, app] in
            let page = id().flatMap { self?.tabs[$0] }
            return Values(
                page, tab?.sound, tab?.loading, self?.folders.shown, page.map { SiteIcons.of(app).icon($0.address) },
                id().flatMap { BrowserMarks.driven(nil, app)[$0] }.map { [$0.session, String(describing: $0.hold)] })
        } changed: { [weak self, weak strip] _ in
            guard let self, let strip, let page = id().flatMap({ self.tabs[$0] }) else { return }
            side.show(page, on: strip)
        }
        card.pin(strip)
        return card
    }

    /// Puts a tab beside the chats that have the window to themselves, or else at the right of the page used last. Four
    /// have no room for one more: it takes the place of the page not used for the longest.
    func putBeside(_ id: String) {
        guard app.workbench.inPlace else { return come(id, in: .both) }
        guard let front = tabs.front else { return }
        let there = byUse(tabs.unit(front).filter { $0 != id })
        if tabs.unit(front).contains(id) || there.isEmpty {
            tabs.front = id
        } else if there.count < PlaceTabs.Split.most {
            split(there[0], with: id)
        } else {
            drop(id, .init(page: 0, side: nil), on: there[there.count - 1])
        }
        app.workbench.showWeb()
    }
}
