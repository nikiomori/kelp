// The tabs of the user's other Macs. Each Mac keeps a list of its own in a folder the user chose (one in iCloud Drive,
// say) and reads the others' lists there. None writes in another's, so no Mac can close or lose a tab of another.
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
        spaces = all.kept.spaces.filter { $0.locks != true }.map(Self.bare).filter { !$0.tabs.pages.isEmpty }
    }

    /// The list in a file, which could be anyone's: only what can stand in the browser is taken from it.
    init?(_ data: Data, named file: String) throws {
        var list = try JSONDecoder().decode(MacTabs.self, from: data)
        guard list.id == file, UUID(uuidString: file) != nil else { return nil }
        list.name = String(list.name.prefix(80))
        list.spaces = list.spaces.filter { UUID(uuidString: $0.id) != nil }.map(Self.bare)
        self = list
    }

    private static func bare(_ space: PlaceSpaces.Space) -> PlaceSpaces.Space {
        var space = space, tabs = space.tabs
        tabs.groups.removeAll { UUID(uuidString: $0.id) == nil || $0.live != nil && $0.live?.feed == nil }
        let groups = Set(tabs.groups.map(\.id))
        tabs.pages.removeAll { page in
            UUID(uuidString: page.id) == nil || !isWeb(page.address) || page.pinnedAt.map(isWeb) == false
                || page.group.map(groups.contains) == false
        }
        for index in tabs.pages.indices {
            tabs.pages[index].title = String(tabs.pages[index].title.prefix(200))
            (tabs.pages[index].beside, tabs.pages[index].opener, tabs.pages[index].seen) = (nil, nil, nil)
        }
        (tabs.closed, tabs.closedFolders, tabs.splits) = ([], nil, nil)
        if tabs[tabs.front] == nil { tabs.front = nil }
        (space.tabs, space.isPrivate, space.locks) = (tabs, nil, nil)
        return space
    }
    /// An address with a password in it stays on its Mac.
    private static func isWeb(_ address: String) -> Bool {
        guard address.count < 8000, let url = URLComponents(string: address) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.user == nil && url.password == nil
    }
}

extension PlaceSpaces.Space {
    /// The space with ids of its own, to stand beside the one it's a copy of.
    func copied() throws -> Self {
        var text = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        for id in [id] + tabs.pages.map(\.id) + tabs.groups.map(\.id) {
            text = text.replacingOccurrences(of: id, with: UUID().uuidString)
        }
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
        var id = UUID().uuid, wait = timespec(tv_sec: 1, tv_nsec: 0)
        _ = withUnsafeMutableBytes(of: &id) { $0.baseAddress.map { gethostuuid($0, &wait) } }
        return UUID(uuid: id).uuidString
    }
    /// A Mac not heard of for so long isn't shown, and a file larger than any list is left alone.
    nonisolated static let longest: TimeInterval = 60 * 24 * 3600, largest = 5_000_000

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var id = UUID().uuidString
    private(set) var folder: URL?
    /// Those that have a list there, the one used last first.
    private(set) var macs: [MacTabs] = []
    /// Why the folder can't be written or read.
    private(set) var problem: String?
    @ObservationIgnored let soon = Debounce()

    private init(_ app: AppModel) {
        self.app = app
        track(owner: self) {
            app.uiState.loaded
        } changed: { [weak self] in
            if $0 { self?.start() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Limit: read as Kelp comes forward, not as another Mac writes.
            MainActor.assumeIsolated { _ = Task { await self?.read() } }   // AppKit calls it on the main queue
        }
    }

    private func start() {
        guard folder == nil else { return }   // chosen before the state came
        let kept = app.uiState[Self.key].flatMap { value in
            Logger.kelp("browser").attempt("reading where the Macs' tabs are") { try value.decode(Kept.self) }
        }
        if let kept, kept.mac == Self.hardware { id = kept.id }
        folder = kept?.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        changed()
        Task { await read() }
    }

    /// Keeps this Mac's list in a folder from now on, or with none takes it away.
    func use(_ url: URL?) async {
        soon.cancel()
        if let old = folder, !(await take(from: old)) {
            Banner.show(
                String(localized: "Couldn’t remove the list of this Mac’s tabs from “\(old.lastPathComponent)”."),
                style: .error)
        }
        (folder, macs, problem) = (url, [], nil)
        app.uiState[Self.key] = Logger.kelp("browser").attempt("keeping where the Macs' tabs are") {
            try JSONValue.from(Kept(id: id, folder: url?.path, mac: Self.hardware))
        }
        await write()
        await read()
    }

    /// The tabs changed: they are written once they've been still for a while.
    func changed() {
        if folder != nil { soon.after(5) { [weak self] in Task { await self?.write() } } }
    }

    nonisolated private static func lists(in folder: URL) -> URL { folder.appending(path: "Kelp Tabs") }

    func write() async {
        guard let folder, let all = BrowserPlace.kept(app) else { return }
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
        let list = MacTabs(id: id, name: name, of: all), id = id
        await run(folder) {
            let lists = Self.lists(in: folder)
            if !FileManager.default.fileExists(atPath: lists.path) {
                // Not the folder itself: a disk that isn't there stays that way.
                try FileManager.default.createDirectory(at: lists, withIntermediateDirectories: false)
            }
            try JSONEncoder().encode(list).write(to: lists.appending(path: id + ".json"), options: .atomic)
        }
        if folder != self.folder { await take(from: folder) }   // turned off as it was written
    }

    func read() async {
        guard let folder else { return }
        let id = id
        let found = await run(folder) {
            let lists = Self.lists(in: folder)
            guard FileManager.default.fileExists(atPath: lists.path) else { return [MacTabs]() }
            let files = try FileManager.default.contentsOfDirectory(
                at: lists, includingPropertiesForKeys: [.fileSizeKey])
            return files.compactMap { file in
                let name = file.deletingPathExtension().lastPathComponent
                guard file.pathExtension == "json", name != id else { return nil }
                return Logger.kelp("browser").attempt("reading another Mac's tabs") {
                    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= Self.largest else { return nil }
                    return try MacTabs(Data(contentsOf: file), named: name)
                } ?? nil
            }
        }
        guard let found, folder == self.folder else { return }
        macs = found.filter { -$0.at.timeIntervalSinceNow < Self.longest }.sorted { $0.at > $1.at }
    }

    /// Takes this Mac's list out of a folder. The others' stay.
    @discardableResult
    private func take(from folder: URL) async -> Bool {
        let file = Self.lists(in: folder).appending(path: id + ".json")
        let done: Void? = await run(folder) {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        return done != nil
    }

    /// Works in the folder, off the main thread: a file in iCloud Drive comes down as it is read.
    @discardableResult
    private func run<T: Sendable>(_ folder: URL, _ work: @escaping @Sendable () throws -> T) async -> T? {
        let result = await Task.detached { Result { try work() } }.value
        let isOurs = folder == self.folder   // or it was left while this ran
        switch result {
        case .success(let made):
            if isOurs { problem = nil }
            return made
        case .failure(let error):
            if isOurs { problem = error.localizedDescription }
            return nil
        }
    }

    // MARK: what the user sees

    /// The addresses there, for the command bar.
    var pages: [PlaceTabs.Page] { macs.flatMap(\.spaces).flatMap(\.tabs.pages) }

    /// Each Mac with its tabs, and its spaces to copy.
    func add(to menu: NSMenu, _ place: BrowserPlace) {
        for mac in macs.prefix(5) {
            let there = NSMenu()
            there.autoenablesItems = false
            let ago = mac.at.formatted(.relative(presentation: .named))
            there.add(String(localized: "Updated \(ago)")) {}.isEnabled = false
            for space in mac.spaces {
                there.addItem(.sectionHeader(title: space.name))
                for page in space.tabs.pages.prefix(30) {
                    let item = there.add(page.called) { place.opens(page.address) }
                    item.toolTip = page.address
                    item.image = .symbol(page.stays ? "pin" : "globe")
                }
            }
            if !mac.spaces.isEmpty { there.addItem(.separator()) }
            for space in mac.spaces {
                there.add(String(localized: "Copy the Space “\(space.name)” Here")) { place.copy(space) }
            }
            menu.add(String(localized: "Tabs on \(mac.name)"), submenu: there)
        }
        if !macs.isEmpty { menu.addItem(.separator()) }
    }
}

extension BrowserPlace {
    /// Adds a copy of another Mac's space, with its pinned tabs and folders, and shows it. Its pages load as they are
    /// gone to.
    func copy(_ space: PlaceSpaces.Space) {
        guard let made = Logger.kelp("browser").attempt("copying a space", { try space.copied() }) else {
            return Banner.show(String(localized: "Couldn’t copy the space."), style: .error)
        }
        var all = all
        all.spaces.append(made)
        all.spaces[all.spaces.count - 1].tabs.tidy()
        all.current = made.id
        self.all = all
    }
}
