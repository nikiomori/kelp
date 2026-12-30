// Where each of the user's tabs was: its Back list and its place on the page, kept on this Mac. So a tab is as it was
// after Kelp starts again, and when it's reopened, and not only at the same address.
import AppKit
import Core
import KelpKit
import WebKit
import os

@MainActor
final class PageStates {
    static func of(_ app: AppModel) -> PageStates { app.part { PageStates() } }

    struct Kept: Codable, Equatable, Sendable {
        /// The page it was at. A tab that is at another address by now (another Mac's change) opens that one.
        var address: String
        /// WebKit's own record. Text typed in fields is in it, passwords aren't.
        var state: Data
        /// `BrowserTab.usedSavedPassword`, which no agent may get past with Back.
        var usedPassword: Bool
    }
    /// A record past this is of a page that keeps its own data there; its tab opens at its address.
    nonisolated static let most = 2_000_000

    private let folder: URL
    /// Writes one after the other, off the main thread.
    private let writes = DispatchQueue(label: "dev.kelp.page-states", qos: .utility)
    private var ends: NSObjectProtocol?

    init(folder: URL = Paths.root.appendingPathComponent("browser-tabs", isDirectory: true)) { self.folder = folder }

    private func file(_ id: String) -> URL? {
        id.contains("/") || id.hasPrefix(".") ? nil : folder.appendingPathComponent(id + ".plist")
    }

    func keep(_ kept: Kept, of id: String) {
        guard let file = file(id), kept.state.count <= Self.most else { return }
        let folder = folder
        writes.async {
            Logger.kelp("browser").attempt("keeping where a tab was") {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try PropertyListEncoder().encode(kept).write(to: file, options: .atomic)
            }
        }
    }
    func read(_ id: String) -> Kept? {
        finish()
        guard let data = file(id).flatMap({ FileManager.default.contents(atPath: $0.path) }) else { return nil }
        return Logger.kelp("browser").attempt("reading where a tab was") {
            try PropertyListDecoder().decode(Kept.self, from: data)
        }
    }
    /// Forgets the tabs that are none of `ids`.
    func keep(only ids: Set<String>) {
        let folder = folder
        writes.async {
            for name in FileManager.default.subpaths(atPath: folder.path) ?? []
            where !ids.contains((name as NSString).deletingPathExtension) {
                Logger.kelp("browser").attempt("forgetting where a tab was") {
                    try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                }
            }
        }
    }
    /// Forgets the tabs written down since `start`.
    func forget(since start: Date) {
        let folder = folder
        writes.async {
            for name in FileManager.default.subpaths(atPath: folder.path) ?? [] {
                Logger.kelp("browser").attempt("forgetting where a tab was") {
                    let file = folder.appendingPathComponent(name)
                    let written = try file.resourceValues(forKeys: [.contentModificationDateKey])
                    if written.contentModificationDate ?? .now >= start { try FileManager.default.removeItem(at: file) }
                }
            }
        }
    }
    /// Waits for what is being written.
    func finish() { writes.sync {} }

    /// Writes the open pages down as Kelp quits, and forgets the tabs that are gone.
    func follow(_ place: BrowserPlace) {
        keep(only: place.all.remembered)
        ends = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak place, weak self] _ in
            MainActor.assumeIsolated {   // delivered on the main queue
                place.map { place in place.live.forEach { place.keepState(of: $0.value, as: $0.key) } }
                self?.finish()
            }
        }
    }
    isolated deinit { ends.map(NotificationCenter.default.removeObserver) }
}

extension PlaceSpaces {
    /// The tabs that are written down, open and closed: none of a private space, nor of one that locks.
    var remembered: Set<String> {
        let open = spaces.filter { $0.isPrivate != true && $0.locks != true }.map(\.tabs)
        let closed = open.flatMap { $0.closed + ($0.closedFolders ?? []).flatMap(\.pages) }
        return Set((open.flatMap(\.pages) + closed).map(\.id))
    }
}

extension BrowserPlace {
    /// Writes down where a tab is. One that sent a form isn't: the record holds what was sent, a password too, and Back
    /// would send it once more.
    func keepState(of tab: BrowserTab, as id: String) {
        guard !tab.isPrivate, !tab.asked.sentForm, tab.failed == nil, let url = tab.page.url,
            tab.web.backForwardList.currentItem?.url == url,   // not on the way to another
            all.remembered.contains(id), SiteIcons.site(url.absoluteString) != nil,
            let state = tab.web.interactionState as? Data
        else { return }
        PageStates.of(app).keep(
            .init(address: tab.uri, state: state, usedPassword: tab.usedSavedPassword), of: id)
    }

    /// Forgets the tabs that are gone for good since `old`, or in a space that locks now.
    func forgetStates(since old: PlaceSpaces) {
        let now = all.remembered
        if !old.remembered.isSubset(of: now) { PageStates.of(app).keep(only: now) }
    }

    /// Loads a tab's page: as it slept, or as it was before Kelp quit or the tab closed.
    func made(_ page: PlaceTabs.Page) -> BrowserTab {
        let space = all.space(holding: page.id)
        let tab =
            asleep.removeValue(forKey: page.id)?() as? BrowserTab
            ?? BrowserTab(uri: page.address, app: app, workspace: space, asleep: kept(page, in: space), home: self)
        live[page.id] = tab
        return tab
    }

    /// A tab's page as it was, when that is known and the tab is still there.
    func kept(_ page: PlaceTabs.Page, in space: String?) -> SleepingPage? {
        guard all.remembered.contains(page.id), let kept = PageStates.of(app).read(page.id),
            kept.address == page.address, let url = URL(string: page.address)
        else { return nil }
        return SleepingPage(
            page: (url, page.title), state: kept.state,
            store: store(in: space) ?? BrowserTab.store(app.profile(ofWorkspace: space)), muteChoice: nil,
            conditions: PageConditions(), usedSavedPassword: kept.usedPassword)
    }
}

extension BrowserTab {
    /// Writes down where it is, as one of the browser's tabs.
    func keepState() { home?.id(of: self).map { home?.keepState(of: self, as: $0) } }
}
