// The browser's folders of a site's news: its newest articles, each a tab, until the user closes it.
import AppKit
import DesignKit
import KelpKit

/// Reads the feeds of the folders in the space that shows, every half hour while the browser is on screen.
@MainActor @Observable
final class FeedFolders {
    struct Read: Equatable {
        var feed: Feed?
        var problem: String?
        /// When it was last read.
        var at: Date?
        var next: Date
    }
    static let every: TimeInterval = 30 * 60, retry: TimeInterval = 5 * 60
    @ObservationIgnored private unowned let place: BrowserPlace
    /// By the feed's address.
    private(set) var reads: [String: Read] = [:]
    @ObservationIgnored private var reading: Set<String> = []
    @ObservationIgnored let again = Debounce()
    var onScreen = false

    init(_ place: BrowserPlace) {
        self.place = place
        track(owner: self) { [weak self] () -> [String] in
            guard let self, onScreen else { return [] }
            return folders.compactMap(\.live?.feed?.url)
        } changed: { [weak self] _ in
            self?.readDue()
        }
        track(owner: self) { [weak self] in
            Values(self?.reads, self?.folders, self.map { Set($0.place.live.keys) })
        } changed: { [weak self] _ in
            self?.fill()
        }
    }

    private var folders: [PlaceTabs.Group] { place.tabs.groups.filter { $0.live?.feed != nil } }

    func readDue(now: Date = .now) {
        again.cancel()
        let urls = Set(folders.compactMap(\.live?.feed?.url))
        guard onScreen, !urls.isEmpty else { return }
        for url in urls where reads[url].map({ $0.next <= now }) ?? true {
            Task { await read(url) }
        }
        again.after(Self.retry) { [weak self] in self?.readDue() }
    }
    func read(_ url: String) async {
        guard reading.insert(url).inserted else { return }
        defer { reading.remove(url) }
        do {
            took(try await Feed.find(url).feed, from: url)
        } catch {
            reads[url] = Read(
                feed: reads[url]?.feed, problem: error.localizedDescription, at: reads[url]?.at,
                next: .now.addingTimeInterval(Self.retry))
        }
    }
    private func took(_ feed: Feed, from url: String) {
        reads[url] = Read(feed: feed, at: .now, next: .now.addingTimeInterval(Self.every))
    }

    private func fill() {
        for folder in folders {
            guard let url = folder.live?.feed?.url, let feed = reads[url]?.feed else { continue }
            place.tabs.fill(folder.id, with: feed, open: place.loaded)
        }
    }

    /// Says why a folder isn't up to date.
    func note(_ source: Feed.Source) -> LiveFolders.Note? {
        reads[source.url]?.problem.map { LiveFolders.Note(words: String(localized: "Can’t read"), why: $0) }
    }

    /// Makes a folder of a site's news, from its address or its feed's.
    func add(_ address: String) async {
        let space = place.all.current
        do {
            let (url, feed) = try await Feed.find(address)
            guard let index = place.all.spaces.firstIndex(where: { $0.id == space }) else { return }
            if let there = place.all.spaces[index].tabs.groups.first(where: { $0.live?.feed?.url == url }) {
                return Banner.show(String(localized: "The folder “\(there.name)” has this site’s news."))
            }
            took(feed, from: url)
            let name = feed.title.isEmpty ? URL(string: url)?.host ?? url : feed.title
            place.all.spaces[index].tabs.makeLive(name, from: .init(feed: .init(url: url)))
        } catch {
            Banner.show(error.localizedDescription, style: .error)
        }
    }

    /// What a folder's menu has for its feed.
    func add(to menu: NSMenu, _ folder: String, _ source: Feed.Source) {
        menu.addItem(.separator())
        if let at = reads[source.url]?.at {
            let time = at.formatted(date: .omitted, time: .shortened)
            menu.add(String(localized: "Updated at \(time)")) {}.isEnabled = false
        }
        menu.add(String(localized: "Update Now")) { [weak self] in Task { await self?.read(source.url) } }
        let most = NSMenu()
        for count in Feed.Source.choices {
            most.add(String(localized: "\(count) Articles")) { [weak self] in
                self?.place.tabs.change(group: folder) { $0.live?.feed?.most = count }
            }.state = count == source.most ?? Feed.Source.usual ? .on : .off
        }
        menu.add(String(localized: "Show"), submenu: most)
        menu.addItem(.separator())
    }
}
