import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

private typealias Folder = BrowserImport.Folder
private typealias Link = BrowserImport.Link

private let bookmarks = """
    {"roots": {
      "bookmark_bar": {"type": "folder", "name": "Bookmarks bar", "children": [
        {"type": "url", "name": "Tides", "url": "https://tide.example/"},
        {"type": "url", "name": "A script", "url": "javascript:alert(1)"},
        {"type": "folder", "name": "Work", "children": [
          {"type": "folder", "name": "Empty", "children": []},
          {"type": "folder", "name": "Docs", "children": [
            {"type": "url", "name": "Guide", "url": "https://docs.example/guide"}]},
          {"type": "url", "name": "Board", "url": "http://board.example/1"}]}]},
      "other": {"type": "folder", "name": "Other bookmarks", "children": []},
      "trash": {"type": "folder", "name": "Trash", "children": [
        {"type": "url", "name": "Gone", "url": "https://gone.example/"}]}},
     "version": 1}
    """
private let found: [BrowserImport.Folder] = [
    Folder(name: "Bookmarks bar", links: [Link(address: "https://tide.example/", title: "Tides")]),
    Folder(name: "Work", links: [Link(address: "http://board.example/1", title: "Board")]),
    Folder(name: "Docs", links: [Link(address: "https://docs.example/guide", title: "Guide")])
]

/// Two folders of one name say which folder each was in. One at the top has nothing to say.
@Test func foldersOfOneNameSayWhereTheyWere() throws {
    func folder(_ name: String, _ inside: String) -> String { #"{"name":"\#(name)","children":[\#(inside)]}"# }
    let page = #"{"name":"P","url":"https://p.example"}"#
    let bar = folder("Bar", folder("Work", folder("Docs", page)) + "," + folder("Home", folder("Docs", page)))
    let other = folder("Docs", page)
    let read = try BrowserImport.chromium(Data(#"{"roots":{"bookmark_bar":\#(bar),"other":\#(other)}}"#.utf8))
    #expect(read.map(\.name) == ["Docs (Work)", "Docs (Home)", "Docs"])
}

/// Each folder that holds pages comes as one, wherever it was; what isn't a web page, and the bin, stay.
@Test func anotherBrowsersFoldersAreRead() throws {
    #expect(try BrowserImport.chromium(Data(bookmarks.utf8)) == found)
    #expect(throws: (any Error).self) { try BrowserImport.chromium(Data("not json".utf8)) }
}

@Test(arguments: [
    (   // Safari's and Chrome's
        """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <TITLE>Bookmarks</TITLE><H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>
            <DL><p>
                <DT><A HREF="https://tide.example/" ADD_DATE="2" ICON="data:image/png;base64,iVBO">Tides</A>
                <DT><A HREF="javascript:alert(1)">A script</A>
                <DT><H3 FOLDED>Work</H3>
                <DL><p>
                    <DT><H3>Docs</H3>
                    <DL><p><DT><A HREF="https://docs.example/guide">Guide</A></DL><p>
                    <DT><A HREF="http://board.example/1">Board</A>
                </DL><p>
            </DL><p>
        </DL><p>
        """, found
    ),
    (   // loose ones, codes in names and addresses, a file cut short
        """
        <dl><dt><a href="https://a.example/?x=1&amp;y=2">Q&amp;A &#8212; &lt;b&gt;</a>
        <dt><h3>R&amp;D</h3><dl><dt><a href="https://b.example/">B</a>
        """,
        [
            Folder(name: "Bookmarks", links: [Link(address: "https://a.example/?x=1&y=2", title: "Q&A — <b>")]),
            Folder(name: "R&D", links: [Link(address: "https://b.example/", title: "B")])
        ]
    ), ("<p>Nothing</p>", [])
])
private func anExportedFileIsRead(html: String, folders: [BrowserImport.Folder]) {
    #expect(BrowserImport.exported(html) == folders)
}

/// The browsers are found by their files, and a profile is named only where there are several.
@Test func theBrowsersOnThisMacAreFound() throws {
    let support = URL(fileURLWithPath: tmp().path)
    defer { try? FileManager.default.removeItem(at: support) }
    func put(_ path: String, _ text: String = "{}") throws {
        let file = support.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    try put("Dia/User Data/Default/Bookmarks")
    try put("Dia/User Data/Crashpad/settings.dat")
    try put("Google/Chrome/Default/History")
    try put("Google/Chrome/Profile 1/Bookmarks")
    try put("Google/Chrome/Local State", #"{"profile":{"info_cache":{"Profile 1":{"name":"Work"}}}}"#)
    try put("Vivaldi/Local State")   // it was here once
    #expect(
        BrowserImport.sources(in: support).map(\.name) == ["Chrome (Default)", "Chrome (Work)", "Dia"])
}

/// Brought in once more, the space there is gets what is new, in the folder it belongs in, and nothing twice.
@Test func bookmarksBroughtTwiceAreKeptOnce() throws {
    var all = PlaceSpaces()
    all.add("Dia", found)
    let first = all.tabs, home = try #require(all.spaces.first?.id)
    all.current = home
    var later = found
    let second = BrowserImport.Link(address: "https://board.example/2", title: "Second board")
    later[1] = .init(name: "Work", links: found[1].links + [second])
    later.append(.init(name: "Trips", links: [.init(address: "https://trip.example/", title: "Trip")]))
    all.add("Dia", later)
    #expect(all.spaces.count == 2 && all.current != home && all.tabs.front == first.front)
    #expect(all.tabs.groups.map(\.name) == ["Bookmarks bar", "Work", "Docs", "Trips"])
    #expect(all.tabs.pages.map(\.title) == ["Tides", "Board", "Second board", "Guide", "Trip", ""])
}

/// They come folded in a space of their own, over a new tab; one opened and closed is still there, and the space taken
/// away takes them all.
@Test func bookmarksGetASpaceOfTheirOwn() throws {
    var all = PlaceSpaces()
    let home = all.current, before = all.tabs.pages
    all.add("Dia", found)
    #expect(all.spaces.map(\.name).last == "Dia" && all.spaces[0].tabs.pages == before)
    #expect(
        all.tabs.groups.map(\.name) == ["Bookmarks bar", "Work", "Docs"]
            && all.tabs.groups.map(\.folded) == [false, true, true])
    #expect(all.tabs.pages.map(\.title) == ["Tides", "Board", "Guide", ""])
    #expect(all.tabs.shown.map(\.title) == ["Tides", ""] && all.tabs.shown.last?.id == all.tabs.front)
    let tides = try #require(all.tabs.pages.first?.id)
    #expect(all.tabs[tides]?.stays == true)
    all.tabs.front = tides
    all.tabs.pages[0].address = "https://tide.example/today"
    all.tabs.rest(tides)
    #expect(all.tabs[tides]?.address == "https://tide.example/" && all.tabs.front != tides)
    all.remove(all.current)
    #expect(all.current == home && all.pages == before)
}

/// More bookmarks than Kelp keeps well: the first ones come, and the question says how many stay.
@Test func manyBookmarksAreCutAndSaidSo() {
    func folder(_ name: String, _ count: Int) -> BrowserImport.Folder {
        Folder(name: name, links: (0..<count).map { Link(address: "https://a.example/\($0)", title: "") })
    }
    let taken = BrowserImport(folders: [folder("a", 1500), folder("b", 700), folder("c", 5)]).taken
    #expect(taken.folders.map(\.links.count) == [1500, 500] && taken.left == 205)
    #expect(taken.words("Dia").contains("the other 205 stay in Dia"))
    #expect(!BrowserImport(folders: found).taken.words("Dia").contains("stay"))
}

/// What the user puts in a folder is kept there, as a pinned tab is, and stays pinned when the folder goes.
@Test func aTabPutInAFolderStays() throws {
    var tabs = PlaceTabs()
    let one = tabs.open("https://a.example/"), two = tabs.open("https://b.example/", from: one)
    let blank = tabs.open(PlaceTabs.blank)
    tabs.makeGroup("Trip", with: [one])
    let trip = tabs.groups.first?.id
    #expect(tabs[one]?.stays == true && tabs[two]?.stays == false)
    let link = tabs.open("https://a.example/hotels", from: one)
    #expect(tabs[link]?.loose == true)   // a link from it is a tab like any other
    tabs.put(two, in: trip)
    tabs.put(blank, in: trip)
    #expect(tabs[two]?.stays == true && tabs[blank]?.stays == false)
    tabs.put(two, in: nil)
    #expect(tabs[two]?.pinned == true && tabs.shelf == [trip, two])   // out of it, it's still kept
    tabs.move(two, to: .loose(0))
    #expect(tabs[two]?.stays == false)
    tabs.ungroup(try #require(trip))
    #expect(tabs.shelf == [one] && tabs[one]?.pinned == true && tabs[blank]?.loose == true)
}

extension OneAtATime {
    /// Cleared, the history leaves no page that was closed either, in any space. What is open stays.
    @Test func clearingTheHistoryForgetsWhatWasClosed() async throws {
        let rig = try AskRig(), place = rig.place, kept = (BrowserHistory.urls, BrowserHistory.titles)
        defer {
            UserDefaults.standard.set(kept.0, forKey: BrowserHistory.key)
            UserDefaults.standard.set(kept.1, forKey: BrowserHistory.titlesKey)
            rig.window.orderOut(nil)
        }
        let stays = place.tabs.open("https://stays.example/", inFront: false)
        place.tabs.pin(stays)
        place.tabs.close(place.tabs.open("https://gone.example/", inFront: false))
        let folder = place.tabs.makeGroup("Trip", with: [place.tabs.open("https://trip.example/", inFront: false)])
        place.tabs.close(folder: folder)
        place.all.add("Work")
        place.tabs.close(place.tabs.open("https://work.example/", inFront: false))
        BrowserHistory.visited(try #require(URL(string: "https://gone.example/")), title: "Gone")
        let icons = SiteIcons.of(rig.app),
            dot = try #require(
                NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                    NSColor.red.setFill()
                    rect.fill()
                    return true
                }.tiffRepresentation)
        for site in ["stays.example", "gone.example"] { #expect(icons.take(dot, for: site)) }

        BrowserHistory.clear(in: rig.app)
        #expect(icons.icon("https://stays.example/") != nil && icons.icon("https://gone.example/") == nil)
        #expect(SiteIcons().icon("https://gone.example/") == nil)   // nor in a file
        #expect(BrowserHistory.urls.isEmpty)
        #expect(place.all.spaces.allSatisfy { $0.tabs.closed.isEmpty && ($0.tabs.closedFolders ?? []).isEmpty })
        #expect(place.all.spaces[0].tabs[stays]?.pinned == true)
        #expect(!place.commandRows("gone.example").contains { "\($0)".contains("https://gone.example/") })
        let left = try String(decoding: JSONEncoder().encode(place.all), as: UTF8.self)
        for words in ["gone.example", "trip.example", "work.example"] { #expect(!left.contains(words), "\(words)") }
    }

    /// Clearing the last hour leaves what is older, and what has no time.
    @Test(.timeLimit(minutes: 1)) func clearingAnHourLeavesTheRest() async throws {
        let rig = try AskRig(), place = rig.place, defaults = UserDefaults.standard
        let keys = [BrowserHistory.key, BrowserHistory.titlesKey, BrowserHistory.timesKey]
        let kept = keys.map(defaults.object)
        defer {
            rig.window.orderOut(nil)
            for (key, old) in zip(keys, kept) { defaults.set(old, forKey: key) }
        }
        let names = ["new", "old", "unknown"], pages = names.map { "https://\($0).example/" }
        let now = Date.now, times = [pages[0]: now - 60, pages[1]: now - 7200]
        defaults.set(pages, forKey: BrowserHistory.key)
        defaults.set(Dictionary(uniqueKeysWithValues: zip(pages, names)), forKey: BrowserHistory.titlesKey)
        defaults.set(times.mapValues(\.timeIntervalSinceReferenceDate), forKey: BrowserHistory.timesKey)
        for (page, time) in times {
            place.tabs.close(place.tabs.open(page, inFront: false))
            place.tabs.closed[place.tabs.closed.count - 1].left = time
            let folder = place.tabs.makeGroup(page, with: [place.tabs.open(page + "in", inFront: false)])
            place.tabs.close(folder: folder)
            place.tabs.closedFolders?[(place.tabs.closedFolders?.count ?? 0) - 1].left = time
        }
        BrowserHistory.clear(since: ClearPeriod.hour.start(now: now), in: rig.app)
        #expect(BrowserHistory.urls == [pages[1], pages[2]] && Set(BrowserHistory.titles.keys) == [pages[1], pages[2]])
        #expect(place.tabs.closed.map(\.address) == [pages[1]])
        #expect(place.tabs.closedFolders?.map(\.folder.name) == [pages[1]])
        BrowserHistory.clear(since: ClearPeriod.everything.start(), in: rig.app)
        #expect(BrowserHistory.urls.isEmpty && place.tabs.closed.isEmpty && place.tabs.closedFolders?.isEmpty == true)
    }

    /// A browser's own history file, read while that browser holds it open, joins the pages gone to here.
    @Test(.timeLimit(minutes: 1)) func anotherBrowsersHistoryComesAfterYours() async throws {
        let rig = try await AppRig(), app = rig.app
        let kept = (BrowserHistory.urls, BrowserHistory.titles)
        defer {
            UserDefaults.standard.set(kept.0, forKey: BrowserHistory.key)
            UserDefaults.standard.set(kept.1, forKey: BrowserHistory.titlesKey)
            rig.done()
        }
        await app.uiState.load()
        BrowserHistory.clear()
        BrowserHistory.visited(try #require(URL(string: "https://tide.example/")), title: "Mine")
        let folder = rig.root.appending(path: "Any Browser #1/Default")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(bookmarks.utf8).write(to: folder.appending(path: "Bookmarks"))
        let file = folder.appending(path: "History").path
        let made = await Shell.exec(
            app,
            [
                "/usr/bin/sqlite3", file,
                """
                create table urls(id integer primary key, url, title, visit_count, last_visit_time, hidden default 0);
                insert into urls(url, title, visit_count, last_visit_time, hidden) values
                ('https://old.example/', 'Old', 9, 1, 0), ('https://tide.example/', 'Theirs', 1, 2, 0),
                ('https://new.example/', 'New', 1, 3, 0), ('chrome://settings/', 'Settings', 5, 4, 0),
                ('https://ad.example/', 'Hidden', 5, 5, 1);
                """
            ])
        #expect(made.code == 0, "\(made.stderr)")
        let holder = Process(), input = Pipe(), said = Pipe()   // the other browser, open
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        holder.arguments = [file]
        (holder.standardInput, holder.standardOutput) = (input, said)
        try holder.run()
        defer { holder.terminate() }
        input.fileHandleForWriting.write(
            Data("pragma locking_mode=exclusive;\nbegin exclusive;\n.print locked\n".utf8))
        for try await line in said.fileHandleForReading.bytes.lines where line == "locked" { break }
        let plain = await Shell.exec(app, ["/usr/bin/sqlite3", "-readonly", file, "select url from urls"])
        #expect(plain.code != 0 && plain.stderr.contains("locked"))

        let source = BrowserImport.Source(name: "Any", folder: folder)
        let read = try await BrowserImport.read(source, app)
        #expect(read.folders == found && !read.missed)
        #expect(read.history.map(\.title) == ["New", "Theirs", "Old"])
        read.keep(as: "Any", in: app)
        let ours = ["https://tide.example/", "https://new.example/", "https://old.example/"]
        #expect(BrowserHistory.urls.filter(ours.contains) == ours)   // pages of tests beside this one come in too
        #expect(BrowserHistory.titles["https://tide.example/"] == "Mine")
        #expect(BrowserPlace.kept(app)?.spaces.last?.name == "Any")

        try Data("no database".utf8).write(to: URL(fileURLWithPath: file))
        let broken = try await BrowserImport.read(source, app)
        #expect(broken.missed && broken.folders == found && broken.words("Any").contains("Quit it and try again"))
    }

    /// The browser opened in the first moments, before the daemon's state is read, shows the tabs once it is.
    @Test(.timeLimit(minutes: 1)) func theTabsComeOnceTheyAreRead() async throws {
        let rig = try await AppRig(), app = rig.app
        defer { rig.done() }
        var all = PlaceSpaces()
        all.tabs.open("about:blank#kept")
        #expect(try await rig.app.call(StateSet(key: BrowserPlace.key, value: .from(all))) != nil)
        let place = BrowserPlace(app)
        #expect(place.all.pages.isEmpty)
        await app.uiState.load()
        #expect(try await waitFor { place.all.spaces == all.spaces })
        #expect(place.frontPage != nil)
    }

    /// Nothing comes before the user says so.
    @Test(.timeLimit(minutes: 1), arguments: [false, true]) func theUserIsAskedFirst(agrees: Bool) async throws {
        let rig = try await AppRig(), app = rig.app
        defer { rig.done() }
        await app.uiState.load()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        let folder = rig.root.appending(path: "Default")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(bookmarks.utf8).write(to: folder.appending(path: "Bookmarks"))

        let bringing = Task { await BrowserImport.bring(.init(name: "Dia", folder: folder), to: app) }
        func said(_ sheet: NSWindow?) -> [String] {
            sheet?.contentView?.allSubviews(of: NSTextField.self).map(\.stringValue) ?? []
        }
        let asking = { NSApp.windows.first { said($0.attachedSheet).contains("Import from Dia?") } }
        #expect(try await waitFor { asking() != nil })
        let host = try #require(asking()), sheet = try #require(host.attachedSheet)
        #expect(said(sheet).contains { $0.hasPrefix("Bookmarks: 3.") })
        host.endSheet(sheet, returnCode: agrees ? .alertFirstButtonReturn : .alertSecondButtonReturn)
        await bringing.value
        #expect(BrowserPlace.kept(app)?.spaces.map(\.name) == (agrees ? ["Home", "Dia"] : nil))
        #expect((app.uiState[BrowserImport.key] == nil) == !agrees)
    }

    /// A new tab offers another browser's things until there are a few tabs.
    @Test func theOfferGoesOnceThereAreTabs() {
        let place = BrowserPlace(AppModel())
        for (number, offers) in [true, true, false].enumerated() {
            place.tabs.open(PlaceTabs.blank)   // counts for nothing
            place.tabs.open("https://\(number).example/")
            #expect(place.isNewHere == offers)
        }
    }

    /// Wherever the import was asked for, the user ends up looking at what came: the browser in front, on the new
    /// space, its first folder open in the side.
    @Test(.timeLimit(minutes: 1), arguments: [false, true]) func whatCameIsShown(browserInFront: Bool) async throws {
        let rig = GiveRig(), app = rig.app
        let window = try #require(rig.main.window)
        window.makeKeyAndOrderFront(nil)
        defer {
            rig.done()
            window.orderOut(nil)
        }
        let place = try app.workbench.openBrowser()
        place.restore()
        if !browserInFront { app.workbench.see(.chats) }
        let folder = tmp()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(bookmarks.utf8).write(to: folder.appending(path: "Bookmarks"))

        let bringing = Task { await BrowserImport.bring(.init(name: "Dia", folder: folder), to: app) }
        let asking = { NSApp.windows.first { $0.attachedSheet != nil && $0 === window } }
        #expect(try await waitFor { asking() != nil })
        let sheet = try #require(window.attachedSheet)
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        await bringing.value
        #expect(app.workbench.inPlace && place.all.spaces.last?.id == place.all.current)
        #expect(try await waitFor { place.side.names.count == 3 })
        #expect(BrowserPlace.kept(app)?.spaces.map(\.name).last == "Dia")   // still there the next time
        let open = try #require(place.tabs.pages.first { $0.title == "Tides" }?.id)
        #expect(place.side.row(open)?.window === window)
    }
}
