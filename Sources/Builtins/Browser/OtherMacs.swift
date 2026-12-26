// The tabs of the user's other Macs. Each Mac keeps a list of its own in a folder the user chose (one in iCloud Drive,
// say) and reads the others' lists there. None writes in another's, so no Mac can close or lose a tab of another.
// They are locked with a key that only the user's Macs have (TabsKey.swift).
import AppKit
import Core
import DesignKit
import KelpKit
import SystemConfiguration
import os

/// A Mac's list, as its file has it.
struct MacTabs: Codable, Equatable, Identifiable {
    let id: String
    var name: String, at: Date, spaces: [PlaceSpaces.Space]

    /// What another Mac may know: not the private tabs, the locked spaces, what was closed, nor folders of this Mac's
    /// projects.
    init(id: String, name: String, at: Date = .now, of all: PlaceSpaces) {
        (self.id, self.name, self.at) = (id, name, at)
        spaces = all.kept.spaces.filter { $0.locks != true }.map(Self.bare)
            .filter { !$0.tabs.pages.isEmpty || $0.times != nil }
    }

    /// The list in a file, which could be anyone's: only what can stand in the browser is taken from it.
    init?(_ data: Data, named file: String) throws {
        var list = try JSONDecoder().decode(MacTabs.self, from: data)
        guard list.id == file, UUID(uuidString: file) != nil else { return nil }
        list.name = String(list.name.prefix(80))
        list.spaces = list.spaces.filter { UUID(uuidString: $0.id) != nil }.prefix(30).map(Self.bare)
        self = list
    }

    private static func bare(_ space: PlaceSpaces.Space) -> PlaceSpaces.Space {
        var made = PlaceSpaces.Space(id: space.id, name: String(space.name.prefix(80)), icon: space.icon)
        made.ownLogins = space.ownLogins
        // Each is made anew with what may go along, so what a tab gets later stays here until it's added.
        for group in space.tabs.groups.prefix(most) where UUID(uuidString: group.id) != nil {
            var copy = PlaceTabs.Group(id: group.id, name: String(group.name.prefix(80)), folded: group.folded)
            copy.tint = group.tint
            if let live = group.live {
                guard let feed = live.feed, isWeb(feed.url) else { continue }
                let count = feed.most.flatMap { Feed.Source.choices.contains($0) ? $0 : nil }
                copy.live = .init(feed: .init(url: feed.url, most: count))
            }
            made.tabs.groups.append(copy)
        }
        for page in space.tabs.pages.prefix(most) where UUID(uuidString: page.id) != nil && isWeb(page.address) {
            let feed = made.tabs.group(page.group)?.live?.feed?.url
            guard page.group == nil || made.tabs.group(page.group) != nil, page.pinnedAt.map(isWeb) != false,
                page.project == feed
            else { continue }
            made.tabs.pages.append(
                .init(
                    id: page.id, address: page.address, title: String(page.title.prefix(200)),
                    name: page.name.map { String($0.prefix(200)) }, tile: page.tile, group: page.group,
                    pinnedAt: page.pinnedAt, project: feed))
        }
        made.tabs.order = space.tabs.order?.filter { made.tabs[$0] != nil || made.tabs.group($0) != nil }
        made.times = space.times?.checked
        return made
    }
    /// As many as Kelp takes of another browser's bookmarks.
    private static let most = BrowserImport.most
    /// An address with a password in it stays on its Mac.
    static func isWeb(_ address: String) -> Bool {
        guard address.count < 8000, let url = URLComponents(string: address) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.user == nil && url.password == nil
    }
}

extension PlaceSpaces.Space {
    /// The space with ids of its own, to stand beside the one it's a copy of.
    func copied() throws -> Self {
        var own = self
        own.times = nil
        let ids = [id] + tabs.pages.map(\.id) + tabs.groups.map(\.id)
        let new = Dictionary(ids.map { ($0, UUID().uuidString) }) { first, _ in first }
        let text = String(decoding: try JSONEncoder().encode(own), as: UTF8.self)
            .replacing(/"([0-9A-Fa-f-]{36})"/) { "\"\(new[String($0.1)] ?? String($0.1))\"" }
        return try JSONDecoder().decode(Self.self, from: Data(text.utf8))
    }
}

@MainActor @Observable
final class OtherMacs {
    static func of(_ app: AppModel) -> OtherMacs { app.part { OtherMacs(app) } }
    /// Kept with the browser's tabs: this Mac's id, and the folder while there is one.
    static let key = "browser.otherMacs"
    private struct Kept: Codable { var id: String, folder: String?, mac: String? }
    /// Which Mac this is. One set up from another's copy has its state, and needs an id of its own.
    nonisolated static var hardware: String {
        var id = UUID_NULL, wait = timespec(tv_sec: 1, tv_nsec: 0)
        _ = withUnsafeMutableBytes(of: &id) { $0.baseAddress.map { gethostuuid($0, &wait) } }
        return UUID(uuid: id).uuidString
    }
    /// A Mac not heard of for so long isn't shown, nor more than a few, and a file larger than any list is left alone.
    nonisolated static let longest: TimeInterval = 60 * 24 * 3600, largest = 5_000_000, mostMacs = 5

    @ObservationIgnored let app: AppModel
    @ObservationIgnored private(set) var id = UUID().uuidString
    private(set) var folder: URL?
    /// Those that have a list there, the one used last first.
    private(set) var macs: [MacTabs] = []
    /// Why the folder can't be written or read.
    var problem: String? { unwritten ?? unread }
    private var unwritten: String?
    private var unread: String?
    /// What opens the lists, once this Mac has it, and whether those there need another.
    private(set) var key: TabsKey?
    private(set) var needsCode = false
    @ObservationIgnored let soon = Debounce()
    @ObservationIgnored private var waits = false
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private let news = Debounce()
    @ObservationIgnored private var last: Task<Void, Never>?
    /// What this Mac's file has.
    @ObservationIgnored private var written: [PlaceSpaces.Space]?

    init(_ app: AppModel) {
        self.app = app
        track(owner: self) {
            app.uiState.loaded
        } changed: { [weak self] in
            if $0 { self?.start() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Also as another Mac writes (`watch`), but a disk elsewhere may not tell of it.
            MainActor.assumeIsolated { _ = Task { await self?.read() } }   // AppKit calls it on the main queue
        }
    }

    func start() {
        guard folder == nil else { return }   // chosen before the state came
        let kept = app.uiState[Self.key].flatMap { value in
            Logger.kelp("browser").attempt("reading where the Macs' tabs are") { try value.decode(Kept.self) }
        }
        folder = kept?.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let kept, kept.mac == Self.hardware {
            id = kept.id
        } else if let folder, let old = kept?.id {
            keep()
            inTurn { [self, id] in   // the key came along with the rest of that Mac
                await run(folder) { if let key = try TabsKey.kept(old) { try key.keep(id) } }
            }
        }
        changed()
        Task { await read() }
    }

    private func keep() {
        app.uiState[Self.key] = Logger.kelp("browser").attempt("keeping where the Macs' tabs are") {
            try JSONValue.from(Kept(id: id, folder: folder?.path, mac: Self.hardware))
        }
    }

    /// What is done with the folder, one after another: an older list never lands over a newer one, nor what was read
    /// with an older key.
    @discardableResult
    private func inTurn(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let task = Task { [before = last] in
            await before?.value
            await work()
        }
        last = task
        return task
    }

    /// Keeps this Mac's list in a folder from now on, or with none takes it away.
    func use(_ url: URL?) async {
        let old = folder
        soon.cancel()
        news.cancel()
        watcher = nil
        (waits, folder, macs, needsCode) = (false, url, [], false)
        (unwritten, unread) = (nil, nil)
        keep()
        await inTurn { [self] in
            if let old, !(await take(from: old)) {
                Banner.show(
                    String(localized: "Couldn’t remove the list of this Mac’s tabs from “\(old.lastPathComponent)”."),
                    style: .error)
            }
            // Off on every Mac and on again, there is a new code: what a lost Mac has opens nothing then.
            if url == nil {
                await Task.detached { [id] in TabsKey.forget(id) }.value
                key = nil
            }
            written = nil
            await writeNow()
            await readNow()
        }.value
    }

    /// The tabs changed: they are written in a while, with what else changes until then.
    func changed() {
        guard folder != nil, !waits else { return }
        waits = true
        soon.after(15) { [weak self] in Task { await self?.write() } }
    }

    nonisolated private static func lists(in folder: URL) -> URL { folder.appending(path: "Kelp Tabs") }
    nonisolated private static func file(_ id: String, in folder: URL) -> URL {
        lists(in: folder).appending(path: id + ".tabs")
    }
    /// The other Macs' lists, but those written too long ago and what is too large to be one.
    nonisolated private static func files(in folder: URL, but id: String) throws -> [URL] {
        let lists = lists(in: folder), keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard FileManager.default.fileExists(atPath: lists.path) else {
            _ = try folder.checkResourceIsReachable()   // it says why, when the whole folder is gone
            return []
        }
        return try FileManager.default.contentsOfDirectory(at: lists, includingPropertiesForKeys: Array(keys)).filter {
            let name = $0.deletingPathExtension().lastPathComponent
            guard $0.pathExtension == "tabs", name != id, UUID(uuidString: name) != nil else { return false }
            let about = try $0.resourceValues(forKeys: keys)
            return about.fileSize ?? 0 <= largest
                && -(about.contentModificationDate ?? .now).timeIntervalSinceNow < longest
        }
    }

    /// With the tabs as they are when its turn comes.
    func write() async {
        waits = false
        await inTurn { [self] in await writeNow() }.value
    }
    private func writeNow(withNewKey: Bool = false) async {
        // Not opened yet, the browser has none. Before the state came, they aren't known.
        let none = app.uiState.loaded ? PlaceSpaces() : nil
        guard let folder, let all = BrowserPlace.kept(app) ?? none else { return }
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
        let list = MacTabs(id: id, name: name, of: all), id = id
        guard list.spaces != written else { return }
        let done: TabsKey?? = await run(folder, writes: true) {
            let lists = Self.lists(in: folder)
            var key = try TabsKey.kept(id)
            if key == nil {
                // Others are there already, with a key that this Mac has to be given.
                guard try withNewKey || Self.files(in: folder, but: id).isEmpty else { return nil }
                let made = TabsKey()
                try made.keep(id)
                key = made
            }
            guard let key else { return nil }
            if !FileManager.default.fileExists(atPath: lists.path) {
                // Not the folder itself: a disk that isn't there stays that way.
                try FileManager.default.createDirectory(at: lists, withIntermediateDirectories: false)
            }
            try key.lock(JSONEncoder().encode(list), of: id).write(to: Self.file(id, in: folder), options: .atomic)
            return key
        }
        guard case .some(.some(let key)) = done else { return written = nil }
        written = list.spaces
        if folder == self.folder { self.key = key } else { await take(from: folder) }   // turned off as it was written
    }

    /// A list as it lies there, and the id of its Mac.
    nonisolated private static func sealed(_ file: URL) throws -> (mac: String, Data) {
        (file.deletingPathExtension().lastPathComponent, try Data(contentsOf: file))
    }

    func read() async { await inTurn { [self] in await readNow() }.value }
    private func readNow() async {
        guard let folder else { return }
        let id = id
        let found = await run(folder) {
            let files = try Self.files(in: folder, but: id)
            guard let key = try TabsKey.kept(id) else { return (TabsKey?.none, [MacTabs](), !files.isEmpty) }
            var lists: [MacTabs] = [], locked = false
            for file in files {
                Logger.kelp("browser").attempt("reading another Mac's tabs") {
                    let (mac, sealed) = try Self.sealed(file)
                    guard let list = key.open(sealed, of: mac) else { return locked = true }
                    if let list = try MacTabs(list, named: mac) { lists.append(list) }
                }
            }
            return (key, lists, locked)
        }
        guard let (key, lists, locked) = found, folder == self.folder else { return }
        if watcher == nil { watch(folder) }
        defer { takeNews() }
        self.key = key
        // One whose key was made anew is left out; with none that opens, it's this Mac that lacks the key.
        needsCode = locked && lists.isEmpty
        if key == nil, !locked { changed() }   // the Mac that had one left: this one begins
        macs = Array(
            lists.filter { -$0.at.timeIntervalSinceNow < Self.longest }.sorted { $0.at > $1.at }.prefix(Self.mostMacs))
    }

    /// Reads the lists as another Mac's come.
    private func watch(_ folder: URL) {
        let lists = Self.lists(in: folder).path, id = id
        guard FileManager.default.fileExists(atPath: lists) else { return }
        watcher = FileWatcher(root: lists) { [weak self] paths in
            guard paths.contains(where: { !$0.contains(id) }) else { return }   // its own
            MainActor.assumeIsolated {   // FileWatcher delivers on the main thread
                self?.news.after(1) { Task { await self?.read() } }
            }
        }
    }

    /// Takes the code of another Mac, unless it opens none of the lists there.
    func enter(_ code: String) async -> Bool {
        guard let key = TabsKey(code: code) else { return false }
        var done = false
        await inTurn { [self] in
            guard let folder else { return }
            let id = id
            let opens = await run(folder) {
                var failure: (any Error)?
                let fits = try Self.files(in: folder, but: id).contains { file in
                    do {
                        let (mac, sealed) = try Self.sealed(file)
                        return key.open(sealed, of: mac) != nil
                    } catch {
                        failure = error   // another may still open
                        return false
                    }
                }
                if fits { try key.keep(id) } else if let failure { throw failure }
                return fits
            }
            guard opens == true else { return }
            (done, written) = (true, nil)   // locked anew
            await writeNow()
            await readNow()
        }.value
        return done
    }

    /// Goes on with a code of its own where no Mac is left that has the one of the lists there.
    func startAnew() async {
        await inTurn { [self] in
            written = nil
            await writeNow(withNewKey: true)
            await readNow()
        }.value
    }

    /// The spaces that are the same on several Macs get what is new there.
    private func takeNews() {
        let theirs = macs.flatMap(\.spaces).filter { $0.times != nil }
        guard !theirs.isEmpty, let now = BrowserPlace.kept(app) else { return }
        let place = BrowserPlace.current(app), here = place?.restored == true ? place?.all ?? now : now
        var all = here
        all.take(theirs, open: place?.loaded ?? [])
        if all != here { BrowserPlace.change(app, taken: true) { $0 = all } }
    }

    /// Takes this Mac's list out of a folder. The others' stay.
    @discardableResult
    private func take(from folder: URL) async -> Bool {
        let file = Self.file(id, in: folder)
        let done: Void? = await run(folder) {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        return done != nil
    }

    /// Works in the folder, off the main thread: a file in iCloud Drive comes down as it is read.
    @discardableResult
    private func run<T: Sendable>(
        _ folder: URL, writes: Bool = false, _ work: @escaping @Sendable () throws -> T
    ) async -> T? {
        let result = await Task.detached { Result { try work() } }.value
        var made: T?, problem: String?
        switch result {
        case .success(let value): made = value
        case .failure(let error): problem = error.localizedDescription
        }
        // That it was read says nothing of whether it can be written. Or it was left while this ran.
        if folder == self.folder { if writes { unwritten = problem } else { unread = problem } }
        return made
    }
}
