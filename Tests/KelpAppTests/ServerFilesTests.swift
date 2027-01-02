import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinServers
@testable import DesignKit
@_spi(Window) @testable import KelpKit

private typealias Entry = HostListing.Entry

@MainActor private func texts(_ view: NSView) -> [String] {
    guard !view.isHidden else { return [] }
    let own = (view as? NSTextField)?.stringValue ?? (view as? NSButton)?.title ?? ""
    return (own.isEmpty ? [] : [own]) + view.subviews.flatMap(texts)
}

// MARK: words

/// What the page shows of a file: text whole, a long one its end, a picture or a font as it is, and only words for an
/// archive, a film too big to open or that this Mac doesn't play, what isn't a file, and what the user can't read.
@Test func aServersFileShowsWhatCanBeReadInIt() {
    let mb = 1 << 20
    let rows: [(Entry, HostFileWords.Shown)] = [
        (Entry(name: "jail.local", kind: .file, bytes: 612), .whole),
        (Entry(name: "empty", kind: .file), .whole),
        (Entry(name: "fail2ban.log", kind: .file, bytes: 84 * mb), .end),
        (Entry(name: "syslog.1", kind: .file, bytes: 6 * mb), .end),
        (Entry(name: "main.ts", kind: .file, bytes: 4000), .whole),
        (Entry(name: "logo.png", kind: .file, bytes: 8 * mb), .whole),
        (Entry(name: "Arial.ttf", kind: .file, bytes: 8 * mb), .whole),
        (Entry(name: "server.key", kind: .file, bytes: 1700), .whole),
        (Entry(name: "tune.mid", kind: .file, bytes: 6 * mb), .nothing),
        (Entry(name: "talk.mp4", kind: .file, bytes: 900 * mb), .nothing),
        (Entry(name: "shop.tar.gz", kind: .file, bytes: 10), .nothing),
        (Entry(name: "log", kind: .other), .nothing),
        (Entry(name: "secrets.conf", kind: .file, bytes: 204, mode: 0o600, readable: false), .locked),
        (Entry(name: "root", kind: .folder, mode: 0o700, readable: false), .locked)
    ]
    for (entry, shown) in rows { #expect(HostFileWords.shown(entry) == shown, "\(entry.name)") }
}

@Test func aServersFileSaysWhoseItIsAndWhenItChanged() throws {
    let utc = try #require(TimeZone(identifier: "UTC")), english = Locale(identifier: "en_GB")
    func at(_ text: String) throws -> Double { try Date(text, strategy: .iso8601).timeIntervalSince1970 }
    let now = Date(timeIntervalSince1970: try at("2026-12-13T20:31:00Z"))
    var entry = Entry(name: "jail.local", kind: .file, bytes: 4000, modified: try at("2026-12-03T14:22:00Z"))
    let date = { HostFileWords.date($0, now: now, locale: english, timeZone: utc) }
    // "3 Dec, 14:22" or "3 Dec at 14:22", as the system's version says it.
    let day = date(entry)
    #expect(day.hasPrefix("3 Dec") && day.hasSuffix("14:22"))
    let node = HostNode("/etc/fail2ban/jail.local", entry)
    let facts = { HostFileWords.facts(node, narrow: $0, now: now, locale: english, timeZone: utc) }
    #expect(facts(false) == "/etc/fail2ban · 4 KB · changed \(day) · root, everyone can read")
    #expect(facts(true) == "4 KB · changed \(day) · root")
    entry.modified = try at("2025-11-12T10:00:00Z")
    #expect(date(entry) == "12 Nov 2025")
    for (mode, group, access, locked) in [
        (0o644, "root", "root, everyone can read", "Only root Can Read This"),
        (0o640, "adm", "root, group adm can read", "Only root and Group adm Can Read This"),
        (0o600, "adm", "only root can read", "Only root Can Read This")
    ] {
        (entry.mode, entry.group) = (mode, group)
        #expect(HostFileWords.access(entry) == access)
        if mode != 0o644 { #expect(HostFileWords.locked(entry) == locked) }
    }
    let archive = HostFileWords.noPreview(Entry(name: "a.tar.gz", kind: .file, bytes: 4000))
    #expect(archive.hasPrefix("An archive, 4 KB, made ") && archive.hasSuffix("."))
    #expect(HostFileWords.noPreview(Entry(name: "a.bin", kind: .file, bytes: 4000)).hasPrefix("Not text, 4 KB, "))
    #expect(HostFileWords.noPreview(Entry(name: "pipe", kind: .other)).hasPrefix("It isn’t a file"))
}

@Test(arguments: [("/etc", true), ("~", true), ("~/logs", true), ("jail", false), ("~backup", false), ("", false)])
func aPathIsToldFromANameTyped(typed: String, path: Bool) {
    #expect(HostFileWords.isPath(typed) == path)
}

// MARK: the tree

private func listing(_ folders: [(String, [Entry]?)]) -> HostListing {
    HostListing(path: folders[0].0, user: "deploy", folders: folders.map { .init(path: $0.0, entries: $0.1) })
}

/// A folder read again keeps its rows as the same objects, so the outline keeps what is open; what is gone there goes,
/// and a folder in a file's place is a new row.
@Test func aServersTreeKeepsItsRowsFromOneListingToTheNext() throws {
    var tree = HostTree()
    #expect(tree.isEmpty)
    let etc = Entry(name: "etc", kind: .folder), conf = Entry(name: "a.conf", kind: .file, bytes: 1)
    tree.take(listing([("/etc", [conf, Entry(name: "old", kind: .file)]), ("/", [etc, Entry(name: "x", kind: .file)])]))
    let folder = try #require(tree.node("/etc")), file = try #require(tree.node("/etc/a.conf"))
    #expect(
        tree.rows(nil).map(\.path) == ["/etc", "/x"] && tree.rows(folder).map(\.path) == ["/etc/a.conf", "/etc/old"])
    var grown = conf
    grown.bytes = 9
    tree.take(listing([("/etc", [grown, Entry(name: "new", kind: .file)])]))
    tree.take(listing([("/", [etc, Entry(name: "x", kind: .folder)])]))
    #expect(tree.node("/etc") === folder && tree.rows(folder).first === file && file.entry.bytes == 9)
    #expect(tree.node("/etc/old") == nil && tree.rows(folder).map(\.path) == ["/etc/a.conf", "/etc/new"])
    #expect(tree.node("/x")?.isFolder == true)
    // A folder that can no longer be looked into is locked.
    tree.take(listing([("/etc", nil)]))
    #expect(!folder.entry.readable && tree.rows(folder).isEmpty)
    #expect(HostTree.above("/a/b/c") == ["/a", "/a/b"] && HostTree.above("/a") == [])
}

/// Narrowed by name, the tree shows what matches in the folders read so far, and the folders that lead there.
@Test func aServersTreeNarrowsToNames() throws {
    var tree = HostTree()
    tree.take(
        listing([
            ("/etc", [Entry(name: "Jail.local", kind: .file), Entry(name: "fstab", kind: .file)]),
            ("/", [Entry(name: "etc", kind: .folder), Entry(name: "var", kind: .folder)])
        ]))
    let etc = tree.node("/etc")
    tree.narrow(to: "jail")
    #expect(tree.rows(nil).map(\.path) == ["/etc"] && tree.rows(etc).map(\.path) == ["/etc/Jail.local"])
    tree.take(listing([("/etc", [Entry(name: "jail.d", kind: .folder)])]))   // read again meanwhile
    #expect(tree.rows(etc).map(\.path) == ["/etc/jail.d"])
    tree.narrow(to: "")
    #expect(tree.rows(nil).count == 2)
}

// MARK: the page

/// A server whose files are a folder of this Mac, through the stand-in ssh, and its page in a window.
@MainActor private struct FilesPage {
    let rig: AppRig, files: ServerFiles, host = "files-\(UUID().uuidString.prefix(6))"
    /// The folder on the server, as its own shell names it.
    let there: String
    var connected = HostStats(host: "", connected: true)

    init(_ names: [String: String], width: CGFloat = 1200) async throws {
        _ = localSSH   // before the daemon: it reads KELP_SSH as it starts
        rig = try await AppRig(files: [:])
        rig.app.extensions.reload()   // the Files built-in shows the file
        there = ((rig.root.path + "/there") as NSString).resolvingSymlinksInPath.replacing(
            /^\/tmp\//, with: "/private/tmp/")
        for (name, text) in names {
            let path = there + "/" + name
            try FileManager.default.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: true, encoding: .utf8)
        }
        files = ServerFiles(app: rig.app, host: host) {}
        (connected.disk, connected.diskTotal) = (3 << 30, 8 << 30)
        files.frame = NSRect(x: 0, y: 0, width: width, height: 700)   // a window takes its controller's view's size
        let holder = NSViewController()
        holder.view = files
        rig.show(holder, width, 700)
        files.layoutSubtreeIfNeeded()
    }
    func done() {
        var places = UserDefaults.standard.dictionary(forKey: "servers.filePlaces") ?? [:]
        places[host] = nil
        UserDefaults.standard.set(places, forKey: "servers.filePlaces")
        rig.done()
    }
    /// Opens the page at a path of the folder.
    func go(_ name: String) async {
        files.go(to: there + name)
        await files.going?.value
        await files.pane.opening?.value
    }
    func row(_ name: String) throws -> Int {
        let node = try #require(files.tree.node(there + "/" + name))
        return files.outline.row(forItem: node)
    }
    func choose(_ name: String) async throws {
        files.outline.selectRowIndexes([try row(name)], byExtendingSelection: false)
        await files.pane.opening?.value
    }
    var pane: [String] { texts(files.pane) }
}

extension AppOfItsOwn {
    /// The page opens at the place it was left with the folders over it open, shows the file chosen as a tab does but
    /// read only, and what the disk has left under the tree.
    @Test func aServersFilesOpenWhereTheyWereLeft() async throws {
        let page = try await FilesPage(["etc/jail.local": "bantime = 1h\n", "etc/sub/inner.conf": "x\n"])
        defer { page.done() }
        ServerFiles.remember(page.there + "/etc/jail.local", page.host)
        page.files.show(page.connected)
        await page.files.going?.value
        await page.files.pane.opening?.value
        let files = page.files
        #expect(files.outline.selectedRow == (try page.row("etc/jail.local")) && files.outline.selectedRow > 0)
        let copy = files.pane.copy
        #expect(copy != nil, "\(page.pane)")
        #expect(try String(contentsOfFile: copy ?? "", encoding: .utf8) == "bantime = 1h\n")
        let said = page.pane
        #expect(said.contains("jail.local") && said.contains("Open in Tab") && said.contains("Download"))
        #expect(said.contains("Read Only"))
        #expect(said.contains { $0.hasPrefix(page.there + "/etc · 13 bytes · changed ") }, "\(page.there) \(said)")
        #expect(texts(files).contains("5.00 GB free of 8.00 GB"))
        // A folder is read when it opens.
        files.outline.expandItem(files.tree.node(page.there + "/etc/sub"))
        #expect(try await waitFor(10) { files.tree.node(page.there + "/etc/sub/inner.conf") != nil })
        #expect(try page.row("etc/sub/inner.conf") > 0)
        #expect(ServerFiles.place(page.host) == page.there + "/etc/sub")
    }

    /// A long text opens at its end with a way to follow it; an archive and a locked file say what they are. None of
    /// them offers a tab.
    @Test func aServersFileThatCantShowSaysWhy() async throws {
        let line = String(repeating: "x", count: 99) + "\n"
        let page = try await FilesPage([
            "app.log": String(repeating: line, count: 60_000) + "the end\n", "a.tar.gz": "gz", "secret": "s",
            "shut/inner": ""
        ])
        defer { page.done() }
        for name in ["secret", "shut"] { chmod(page.there + "/" + name, 0) }
        defer { chmod(page.there + "/shut", 0o755) }
        page.files.show(page.connected)
        await page.go("/app.log")
        var said = page.pane
        #expect(said.contains("The last 1 MB of 6 MB") && said.contains("Follow") && !said.contains("Open in Tab"))
        let copy = try String(contentsOfFile: page.files.pane.copy ?? "", encoding: .utf8)
        #expect(copy.hasSuffix("the end\n") && copy.hasPrefix(line) && copy.utf8.count <= HostFileWords.end)
        try await page.choose("a.tar.gz")
        said = page.pane
        #expect(said.contains("No Preview") && said.contains("Download") && !said.contains("The last 1 MB of 6 MB"))
        try await page.choose("secret")
        said = page.pane
        #expect(said.contains("Only \(NSUserName()) Can Read This") && said.contains("Open Terminal Here"))
        #expect(said.contains("You are signed in as \(NSUserName()).") && !said.contains("Download"))
        // A locked folder doesn't open; the pane says why.
        let shut = try #require(page.files.tree.node(page.there + "/shut"))
        page.files.outline.expandItem(shut)
        #expect(!page.files.outline.isItemExpanded(shut) && page.pane.contains("shut"))
    }

    /// When the connection goes, the tree stays, and a file not read yet says so with Connect. Kelp asks the server
    /// nothing until it is back.
    @Test func aServersFilesStayWhenTheConnectionGoes() async throws {
        let page = try await FilesPage(["a.txt": "a\n", "b.txt": "b\n"])
        defer { page.done() }
        page.files.show(page.connected)
        await page.go("/a.txt")
        page.files.show(HostStats(host: page.host, connected: false))
        try await page.choose("b.txt")
        let said = page.pane
        #expect(said.contains("Not Connected to \(page.host)") && said.contains("Connect"))
        #expect(said.contains { $0.hasPrefix("The folder is from ") } && page.files.pane.copy == nil)
        page.files.show(page.connected)
        await page.files.going?.value
        await page.files.pane.opening?.value
        #expect(page.files.pane.copy != nil)
        #expect(try await waitFor(5) { !page.pane.contains("Connect") })   // it fades away
    }

    /// The menu looks, copies and downloads; nothing in it changes the server. What can't be done with a row is off.
    @Test func aServersFileMenuChangesNothingThere() async throws {
        let page = try await FilesPage(["a.txt": "a\n", "a.zip": "z", "sub/x": ""])
        defer { page.done() }
        page.files.show(page.connected)
        await page.go("/a.txt")
        func menu(_ name: String) throws -> [String] {
            let menu = NSMenu()
            page.files.fill(menu, try #require(page.files.tree.node(page.there + "/" + name)))
            return menu.items.filter { !$0.isSeparatorItem }.map { ($0.isEnabled ? "" : "off: ") + $0.title }
        }
        #expect(
            try menu("a.txt") == ["Open in Tab", "Quick Look", "Open Terminal Here", "Download…", "Copy Path"])
        #expect(
            try menu("a.zip")
                == ["off: Open in Tab", "off: Quick Look", "Open Terminal Here", "Download…", "Copy Path"])
        #expect(try menu("sub") == ["Open Terminal Here", "Copy Path"])
    }

    /// In a narrow tab the tree takes an inspector's least width and the header leaves the folder out.
    @Test func aNarrowTabGivesAServersFileTheRoom() async throws {
        let page = try await FilesPage(["a.txt": "a\n"], width: 760)
        defer { page.done() }
        page.files.show(page.connected)
        await page.go("/a.txt")
        #expect(page.files.outline.enclosingScrollView?.frame.width == Metrics.inspectorNarrowest)
        #expect(page.pane.contains { $0.hasPrefix("2 bytes · changed ") })
    }

    /// A download lands where it was asked to, and one that fails leaves nothing and says so.
    @Test func aServersFileDownloads() async throws {
        let page = try await FilesPage(["a.txt": "a\n"])
        defer { page.done() }
        let to = page.rig.root.appendingPathComponent("got.txt")
        #expect(await HostCopy.save(page.there + "/a.txt", from: page.host, to: to, in: page.rig.app))
        #expect(try String(contentsOf: to, encoding: .utf8) == "a\n")
        let none = page.rig.root.appendingPathComponent("none.txt")
        #expect(await !HostCopy.save(page.there + "/gone", from: page.host, to: none, in: page.rig.app))
        #expect(!FileManager.default.fileExists(atPath: none.path))
    }
}
