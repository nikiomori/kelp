// What another browser on this Mac has, brought here: its bookmarks as folders in a space of their own, and the pages
// it went to.
import AppKit
import Core
import DesignKit
import KelpKit
import UniformTypeIdentifiers
import os

/// Limit: browsers built on Chromium are read from their own files. Safari, Firefox and the rest come by the bookmarks
/// file each of them exports, without their history.
struct BrowserImport: Sendable, Equatable {
    struct Link: Sendable, Hashable { let address: String, title: String }
    struct Folder: Sendable, Equatable { let name: String, links: [Link] }
    /// A profile of another browser, by the folder that holds its files.
    struct Source: Sendable, Hashable { let name: String, folder: URL }

    var folders: [Folder] = [], history: [Link] = []
    /// Whether its history is there but couldn't be read.
    var missed = false
    /// How many bookmarks stay behind.
    private(set) var left = 0
    var bookmarks: Int { folders.reduce(0) { $0 + $1.links.count } }

    /// Limit: the browser's tabs are kept whole at each change of one, which many thousands would slow down.
    static let most = 2000
    /// What Kelp takes of it: the first bookmarks, in their folders.
    var taken: BrowserImport {
        var made = self, room = Self.most
        made.folders = folders.compactMap { folder in
            let links = folder.links.prefix(room)
            room -= links.count
            return links.isEmpty ? nil : Folder(name: folder.name, links: Array(links))
        }
        made.left = bookmarks - made.bookmarks
        return made
    }

    // MARK: finding and reading

    private static let log = Logger.kelp("browser")
    /// Where each keeps its profiles, in Application Support.
    static let browsers = [
        ("Arc", "Arc/User Data"), ("Brave", "BraveSoftware/Brave-Browser"), ("Chrome", "Google/Chrome"),
        ("Chromium", "Chromium"), ("Dia", "Dia/User Data"), ("Edge", "Microsoft Edge"),
        ("Opera", "com.operasoftware.Opera"), ("Vivaldi", "Vivaldi")
    ]

    /// The browsers that left something to bring, each profile by its own name where there are several.
    static func sources(in support: URL = .applicationSupportDirectory) -> [Source] {
        browsers.flatMap { name, path -> [Source] in
            let home = support.appending(path: path)
            guard FileManager.default.fileExists(atPath: home.path) else { return [] }
            let inside =
                log.attempt("looking through \(name)'s folder") {
                    try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)
                } ?? []
            let profiles = inside.filter { folder in
                ["Bookmarks", "History"].contains {
                    FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
                }
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard profiles.count > 1 else { return profiles.map { Source(name: name, folder: $0) } }
            let state = log.attempt("reading the names of \(name)'s profiles") {
                try JSONDecoder().decode(
                    JSONValue.self, from: Data(contentsOf: home.appending(path: "Local State")))
            }
            return profiles.map { folder in
                let id = folder.lastPathComponent
                return Source(
                    name: "\(name) (\(state?["profile"]?["info_cache"]?[id]?["name"]?.string ?? id))", folder: folder)
            }
        }
    }

    @MainActor static func read(_ source: Source, _ app: AppModel) async throws -> BrowserImport {
        let marks = source.folder.appending(path: "Bookmarks"), pages = source.folder.appending(path: "History")
        var found = BrowserImport()
        found.folders = try await Task.detached {
            FileManager.default.fileExists(atPath: marks.path) ? try chromium(Data(contentsOf: marks)) : []
        }.value
        guard FileManager.default.fileExists(atPath: pages.path) else { return found }
        let answer = await ask(pages, visits, app)
        let rows = log.attempt("reading \(source.name)'s history") {
            guard answer.code == 0 else { throw RPCError.internalError(answer.stderr) }
            return try Self.history(Data(answer.stdout.utf8))
        }
        (found.history, found.missed) = (rows ?? [], rows == nil)
        return found
    }

    /// Asks a browser's own database, in JSON.
    @MainActor static func ask(_ file: URL, _ query: String, _ app: AppModel) async -> Shell.Result {
        // Immutable: read past the lock an open browser holds on it, and nothing is written beside it.
        let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.path
        return await Shell.exec(app, ["/usr/bin/sqlite3", "-readonly", "-json", "file:\(path)?immutable=1", query])
    }

    /// The pages gone to most, newest first.
    private static let visits = """
        select url, title from (select * from urls where not hidden and url like 'http%'
        order by visit_count desc, last_visit_time desc limit \(BrowserHistory.most)) order by last_visit_time desc
        """
    static func history(_ json: Data) throws -> [Link] {
        if json.isEmpty { return [] }   // sqlite3 prints nothing for no rows
        return try JSONDecoder().decode(JSONValue.self, from: json).array?.compactMap { row in
            row["url"]?.string.map { Link(address: $0, title: row["title"]?.string ?? "") }
        } ?? []
    }

    // MARK: bookmarks

    private struct Shelf {
        var name = "", links: [Link] = [], shelves: [Shelf] = []
        /// Each folder that holds pages of its own, before those inside it, and the name of the one it is in.
        private func all(in parent: String) -> [(folder: Folder, parent: String)] {
            let own = links.filter { $0.address.hasPrefix("http://") || $0.address.hasPrefix("https://") }
            let usual = String(localized: "Bookmarks")
            return (own.isEmpty ? [] : [(Folder(name: name.isEmpty ? usual : name, links: own), parent)])
                + shelves.flatMap { $0.all(in: name) }
        }
        /// The folders of these, one list. Those with one name say where they were too.
        static func folders(_ shelves: [Shelf]) -> [Folder] {
            let all = shelves.flatMap { $0.all(in: "") }, names = Dictionary(grouping: all, by: \.folder.name)
            return all.map { folder, parent in
                guard !parent.isEmpty, names[folder.name, default: []].count > 1 else { return folder }
                return Folder(name: "\(folder.name) (\(parent))", links: folder.links)
            }
        }
    }

    /// The `Bookmarks` file of a browser built on Chromium.
    static func chromium(_ data: Data) throws -> [Folder] {
        func shelf(_ node: JSONValue) -> Shelf {
            var made = Shelf(name: node["name"]?.string ?? "")
            for child in node["children"]?.array ?? [] {
                if let address = child["url"]?.string {
                    made.links.append(Link(address: address, title: child["name"]?.string ?? ""))
                } else {
                    made.shelves.append(shelf(child))
                }
            }
            return made
        }
        let roots = try JSONDecoder().decode(JSONValue.self, from: data)["roots"]
        return Shelf.folders(["bookmark_bar", "other", "synced"].compactMap { roots?[$0] }.map(shelf))
    }

    /// The bookmarks file every browser exports: nested lists (`<DL>`), each after its folder's name (`<H3>`).
    static func exported(_ html: String) -> [Folder] {
        let parts = #/(?is)<h3[^>]*>(.*?)</h3>|<a\s[^>]*?href="([^"]*)"[^>]*>(.*?)</a>|<(/?)dl\b/#
        func plain(_ text: Substring) -> String {
            CFXMLCreateStringByUnescapingEntities(nil, String(text) as CFString, nil) as String
        }
        var open = [Shelf()], name = ""
        for part in html.matches(of: parts) {
            if let folder = part.1 {
                name = plain(folder)
            } else if let address = part.2, let title = part.3 {
                open[open.count - 1].links.append(Link(address: plain(address), title: plain(title)))
            } else if part.4?.isEmpty == true {
                open.append(Shelf(name: name))
                name = ""
            } else if open.count > 1 {
                let closed = open.removeLast()
                open[open.count - 1].shelves.append(closed)
            }
        }
        while open.count > 1 {   // a file cut short
            let closed = open.removeLast()
            open[open.count - 1].shelves.append(closed)
        }
        return Shelf.folders([open[0]])
    }

    // MARK: bringing it

    /// Set once something was brought: a new tab offers it no more.
    static let key = "browser.brought"

    @MainActor static func bring(_ source: Source, to app: AppModel) async {
        do { await offer(try await read(source, app), from: source.name, to: app) } catch {
            Banner.show(
                String(localized: "Couldn’t read \(source.name)’s bookmarks: \(error.localizedDescription)"),
                style: .error)
        }
    }

    @MainActor static func bringFile(to app: AppModel) async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html]
        panel.message = String(
            localized: "Export the bookmarks from Safari, Firefox or another browser, and choose the file.")
        guard await runSheet(panel) == .OK, let url = panel.url else { return }
        do {
            let folders = try await Task.detached {
                exported(String(decoding: try Data(contentsOf: url), as: UTF8.self))
            }
            .value
            await offer(BrowserImport(folders: folders), from: String(localized: "Bookmarks"), to: app)
        } catch { Banner.show(error.localizedDescription, style: .error) }
    }

    /// Says what was found, and brings it once the user agrees.
    @MainActor private static func offer(_ all: BrowserImport, from name: String, to app: AppModel) async {
        let found = all.taken
        guard found.bookmarks + found.history.count > 0 else {
            return Banner.show(
                found.missed ? unread(name) : String(localized: "There is nothing to import from \(name)."))
        }
        guard
            await confirm(
                String(localized: "Import from \(name)?"), detail: found.words(name),
                action: String(localized: "Import"))
        else { return }
        found.keep(as: name, in: app)
        app.uiState[key] = .bool(true)
        // The user sees what came, wherever they asked for it (Settings, while the agents are in front).
        app.workbench.showWeb()
        app.workbench.showPanel(BrowserPlace.panel)
        app.workbench.bringToFront()
        Banner.show(
            found.bookmarks > 0
                ? String(localized: "\(found.bookmarks) bookmarks from \(name) are in this space.")
                : String(localized: "The history of \(name) is in the address bar and under ⌘Y."), style: .done)
    }

    func words(_ name: String) -> String {
        [
            bookmarks > 0
                ? String(localized: "Bookmarks: \(bookmarks). They get a space of their own, “\(name)”.") : nil,
            left > 0 ? String(localized: "Kelp takes the first \(Self.most); the other \(left) stay in \(name).") : nil,
            !history.isEmpty ? String(localized: "Pages of history: \(history.count).") : nil,
            missed ? Self.unread(name) : nil
        ].compactMap { $0 }.joined(separator: "\n")
    }
    private static func unread(_ name: String) -> String {
        String(localized: "The history of \(name) couldn’t be read. Quit it and try again.")
    }

    @MainActor func keep(as name: String, in app: AppModel) {
        if bookmarks > 0 { BrowserPlace.change(app) { $0.add(name, folders) } }
        BrowserHistory.add(history)
    }
}
