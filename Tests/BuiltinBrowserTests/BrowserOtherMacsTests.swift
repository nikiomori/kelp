import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The tabs of the user's other Macs: what a Mac tells the others, what it takes from their files, and the way between
// two of them over a folder.

/// A list says what is open, with its folders, and nothing of what the user keeps to this Mac.
@Test func aMacTellsOnlyWhatItMay() throws {
    var all = PlaceSpaces()
    let home = all.current, a = all.tabs.open("https://a.example/page")
    all.tabs.open(PlaceTabs.blank)
    all.tabs.open("https://me:secret1@b.example/")
    all.tabs.open("kelp-error:page")
    let folder = all.tabs.makeGroup("Trip", with: [a])
    all.tabs.set(beside: "session:secret2", on: a)
    all.tabs.makeLive("secret3", from: .init())
    all.tabs.close(all.tabs.open("https://secret4.example/"))
    all.tabs.makeLive("Secret8", from: .init(feed: .init(url: "https://me:secret7@news.example/rss")))
    let news = "https://news.example/rss"
    let paper = all.tabs.makeLive("News", from: .init(feed: .init(url: news, gone: ["https://secret9.example/"])))
    all.tabs.fill(
        paper, with: Feed(title: "News", items: [.init(address: "https://news.example/1", title: "One")]), open: [])
    all.add("Bank")
    all.tabs.open("https://secret5.example/")
    all.change(all.current) { $0.locks = true }
    all.add("Empty")
    all.openPrivate()
    all.tabs.open("https://secret6.example/")

    let list = MacTabs(id: UUID().uuidString, name: "Studio", of: all)
    #expect(list.spaces.map(\.id) == [home])
    let tabs = try #require(list.spaces.first).tabs
    #expect(Set(tabs.pages.map(\.address)) == ["https://a.example/page", "https://news.example/1"])
    #expect(Set(tabs.groups.map(\.id)) == [folder, paper])
    #expect(tabs.pages.first { $0.id == a }?.group == folder)
    let written = try String(decoding: JSONEncoder().encode(list), as: UTF8.self)
    #expect(!written.lowercased().contains("secret"), "\(written)")

    // A copy keeps the articles in their folder, and a tab that is old on the other Mac isn't closed as unused here.
    var here = PlaceSpaces(try #require(list.spaces.first).copied().tabs)
    here.tabs.tidy()
    #expect(here.tabs.pages.first { $0.title == "One" }?.group == here.tabs.groups.first { $0.name == "News" }?.id)
    #expect(tabs.pages.allSatisfy { $0.came == nil && $0.seen == nil })
}

/// A file there can be anyone's: an address that isn't a web page's, or an id that isn't one, brings nothing in.
@MainActor @Test func aStrangersListBringsOnlyPages() throws {
    let id = UUID().uuidString
    func file(_ page: String, _ address: String, pinnedAt: String? = nil, id own: String = id) throws -> Data {
        var tabs = PlaceTabs()
        tabs.pages = [.init(id: page, address: address, title: String(repeating: "x", count: 900), pinnedAt: pinnedAt)]
        var all = PlaceSpaces(tabs)
        all.spaces[0].locks = true
        var list = MacTabs(id: own, name: "Studio", of: PlaceSpaces())
        list.spaces = all.spaces
        return try JSONEncoder().encode(list)
    }
    let page = UUID().uuidString
    let good = try #require(try MacTabs(file(page, "https://a.example/"), named: id))
    #expect(good.spaces[0].tabs.pages.map(\.title.count) == [200] && good.spaces[0].locks == nil)
    for bad in [
        try file("\"", "https://a.example/"), try file(page, "javascript:alert(1)"),
        try file(page, "file:///etc/hosts"), try file(page, "https://a.example/", pinnedAt: "file:///etc/hosts")
    ] {
        #expect(try MacTabs(bad, named: id)?.spaces.flatMap(\.tabs.pages).isEmpty == true)
    }
    #expect(try MacTabs(file(page, "https://a.example/"), named: UUID().uuidString) == nil)

    // Numbers no Kelp writes, twice the same ids, and more than anyone has.
    var tabs = PlaceTabs()
    tabs.groups = [
        .init(
            id: UUID().uuidString, name: "News", tint: .min,
            live: .init(feed: .init(url: "https://b.example/", most: -1)))
    ]
    tabs.pages = Array(repeating: .init(id: page, address: "https://a.example/"), count: 5000)
    var all = PlaceSpaces(tabs), list = MacTabs(id: id, name: "Studio", of: PlaceSpaces())
    all.spaces = Array(repeating: all.spaces[0], count: 100)
    list.spaces = all.spaces
    let read = try #require(try MacTabs(JSONEncoder().encode(list), named: id))
    #expect(read.spaces.count == 30 && read.spaces[0].tabs.pages.count == 2000)
    var made = PlaceSpaces(try read.spaces[0].copied().tabs)
    made.tabs.tidy()
    let folder = try #require(made.tabs.groups.first)
    #expect(folder.live?.feed?.most == nil)
    _ = PlaceSidebar.tint(folder)
    #expect(try MacTabs(file(page, "https://a.example/", id: "../x"), named: "../x") == nil)
    #expect(throws: (any Error).self) { try MacTabs(Data("{}".utf8), named: id) }
}

/// The code is the key: what one Mac locks opens with it on another, only whole, and only as that Mac's list.
@Test func aCodeOpensWhatItsKeyLocked() throws {
    let key = TabsKey(), mac = UUID().uuidString, list = Data("the list".utf8)
    #expect(key.code.count == 32 && key.code.split(separator: "-").map(\.count) == [4, 4, 4, 4, 4, 4, 2])
    for _ in 0..<200 {
        let one = TabsKey()
        #expect(TabsKey(code: one.code) == one)
        #expect(TabsKey(code: one.code.replacing("0", with: "o").replacing("1", with: "l")) == one)
    }
    let locked = try key.lock(list, of: mac)
    #expect(try #require(TabsKey(code: key.code)).open(locked, of: mac) == list)
    #expect(try key.lock(list, of: mac) != locked)
    #expect(TabsKey().open(locked, of: mac) == nil && key.open(locked, of: UUID().uuidString) == nil)
    var changed = locked
    changed[changed.count - 1] ^= 1
    for bad in [changed, Data(), Data("{}".utf8), list] { #expect(key.open(bad, of: mac) == nil) }
    for bad in ["", "ABCD", String(repeating: "U", count: 26), String(repeating: "Z", count: 26)] {
        #expect(TabsKey(code: bad) == nil, "\(bad)")
    }
}

/// A copy stands beside what it was copied from: the same tabs in the same folders, with ids of its own.
@Test func aCopiedSpaceIsOneOfItsOwn() throws {
    var all = PlaceSpaces()
    let a = all.tabs.open("https://a.example/"), b = all.tabs.open("https://b.example/")
    all.tabs.makeGroup("Trip", with: [a])
    all.tabs.pin(b)
    let was = all.spaces[0], copy = try was.copied()
    #expect(copy.tabs.pages.map(\.address) == was.tabs.pages.map(\.address))
    #expect(copy.tabs.pages.map(\.pinned) == was.tabs.pages.map(\.pinned))
    #expect(copy.tabs.pages.first { $0.address == "https://a.example/" }?.group == copy.tabs.groups[0].id)
    func ids(_ space: PlaceSpaces.Space) -> Set<String> {
        Set([space.id] + space.tabs.pages.map(\.id) + space.tabs.groups.map(\.id))
    }
    #expect(ids(copy).isDisjoint(with: ids(was)) && ids(copy).count == ids(was).count)
}

extension OneAtATime {
    /// Two Macs with one folder see each other's tabs. One that leaves takes only its own list along.
    @Test(.timeLimit(minutes: 1)) func twoMacsSeeEachOthersTabs() async throws {
        let here = try AskRig(), there = try AskRig()
        defer { for rig in [here, there] { rig.window.orderOut(nil) } }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func files() throws -> Int {
            try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Kelp Tabs").path).count
        }
        let mine = OtherMacs.of(here.app), theirs = OtherMacs.of(there.app)
        let tide = there.place.tabs.open("https://tide.example/table", inFront: false)
        there.place.tabs.pages[try #require(there.place.tabs.index(tide))].title = "Tide table"
        await mine.write()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)   // off until chosen
        await theirs.use(folder)
        #expect(theirs.macs.isEmpty && theirs.problem == nil)
        await mine.use(folder)
        // Another Mac needs the code, however it was typed, and until then leaves nothing there.
        #expect(try mine.needsCode && mine.macs.isEmpty && mine.problem == nil && mine.key == nil && files() == 1)
        let code = try #require(theirs.key).code
        for wrong in ["", "7K2M", code + "0", TabsKey().code] { #expect(await !mine.enter(wrong), "\(wrong)") }
        #expect(try mine.needsCode && files() == 1)
        #expect(await mine.enter(" " + code.lowercased().replacingOccurrences(of: "-", with: " ")))
        #expect(!mine.needsCode && mine.key == theirs.key)
        await theirs.read()
        #expect(theirs.macs.map(\.id) == [mine.id] && !theirs.needsCode)
        #expect(mine.pages.map(\.address).contains("https://tide.example/table"))
        #expect(
            here.place.commandRows("tide.example table").contains {   // no page of another run's has these words
                if case .visited("https://tide.example/table", _) = $0 { true } else { false }
            })

        // What changes there is written once it's still, and comes here by itself, or as Kelp comes forward.
        there.place.tabs.open("https://soon.example/", inFront: false)
        theirs.soon.flush()
        #expect(try await waitFor(20) { mine.pages.contains { $0.address == "https://soon.example/" } })
        there.place.tabs.open("https://later.example/", inFront: false)
        theirs.soon.flush()
        #expect(
            try await waitFor {
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
                return mine.pages.contains { $0.address == "https://later.example/" }
            })

        // Nothing there is written again for a tab that is only looked at, and a space that locks is out at once.
        let file = try #require(
            try FileManager.default.contentsOfDirectory(
                at: folder.appending(path: "Kelp Tabs"), includingPropertiesForKeys: nil
            ).first { $0.lastPathComponent.hasPrefix(theirs.id) })
        let before = try Data(contentsOf: file)
        for words in ["tide", "https", "Home", "spaces"] { #expect(before.range(of: Data(words.utf8)) == nil) }
        func list() throws -> String {
            let sealed = try Data(contentsOf: file), key = try #require(theirs.key)
            return String(decoding: try #require(key.open(sealed, of: theirs.id)), as: UTF8.self)
        }
        // In the list alone: the tab itself would load its page, and take its name from there.
        var looked = there.place.all
        looked.spaces[0].tabs.front = tide
        func told(_ all: PlaceSpaces) -> [PlaceSpaces.Space] { MacTabs(id: theirs.id, name: "", of: all).spaces }
        #expect(looked != there.place.all && told(looked) == told(there.place.all))
        await theirs.write()
        #expect(try Data(contentsOf: file) == before)
        let work = there.place.all.current
        there.place.all.add("Open")
        there.place.setLock(of: work, to: true)
        #expect(try await waitFor { try !list().contains("tide.example") })
        there.place.setLock(of: work, to: false)
        there.place.all.remove(there.place.all.current)
        #expect(try await waitFor { try list().contains("tide.example") })

        let menu = here.place.side.closedMenu()
        let mac = try #require(menu.items.first { $0.title.hasPrefix("Tabs on ") }?.submenu)
        #expect(mac.items.contains { $0.title.contains("later.example") && $0.toolTip == "https://later.example/" })
        let copy = try #require(mac.items.first { $0.title == "Copy the Space “Home” Here" })
        #expect(NSApp.sendAction(try #require(copy.action), to: copy.target, from: copy))
        #expect(here.place.all.spaces.count == 2 && here.place.tabs.pages.contains { $0.title == "Tide table" })
        #expect(there.place.all.spaces.count == 1)

        #expect(try files() == 2)
        await theirs.use(nil)
        #expect(try files() == 1 && theirs.folder == nil)
        #expect(try TabsKey.kept(theirs.id) == nil)   // what a Mac that left kept opens nothing
        await mine.read()
        #expect(mine.macs.isEmpty && !mine.needsCode)

        // Two that began at the same moment, before either saw the other, each made a key: a code from one joins them.
        try TabsKey().keep(theirs.id)
        await theirs.use(folder)
        await mine.read()
        #expect(theirs.needsCode && mine.needsCode && theirs.key != nil)
        #expect(await theirs.enter(try #require(mine.key).code))
        await mine.read()
        #expect(!mine.needsCode && mine.macs.map(\.id) == [theirs.id])
        await theirs.use(nil)
        await mine.read()

        // The choice is kept. A Mac set up from this one's copy gets an id of its own, and keeps it.
        let kept = try #require(here.app.uiState[OtherMacs.key]), folderKept = try #require(kept["folder"])
        #expect(kept["id"]?.string == mine.id)
        here.app.uiState[OtherMacs.key] = .object([
            "id": .string(mine.id), "folder": folderKept, "mac": .string("another")
        ])
        let moved = OtherMacs(here.app), again = OtherMacs(here.app)
        moved.start()
        again.start()
        #expect(moved.id != mine.id && here.app.uiState[OtherMacs.key]?["id"]?.string == moved.id)
        await moved.read()
        #expect(moved.key != nil && moved.key == mine.key)   // the code needn't be entered once more
        #expect(again.id == moved.id)

        // A folder that went away is said, not made anew.
        here.place.tabs.open("https://new.example/", inFront: false)
        try FileManager.default.removeItem(at: folder)
        await mine.write()
        #expect(mine.problem != nil && !FileManager.default.fileExists(atPath: folder.path))
        await mine.read()
        #expect(mine.problem != nil)
    }

    /// Ways to be left without the code, or without a list, that each have a way out.
    @Test(.timeLimit(minutes: 1)) func aMacIsNeverLockedOutForGood() async throws {
        let rig = try AskRig()
        defer { rig.window.orderOut(nil) }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let lists = folder.appending(path: "Kelp Tabs"), lost = UUID().uuidString, lostKey = TabsKey()
        try FileManager.default.createDirectory(at: lists, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let left = lists.appending(path: lost + ".tabs")
        let list = MacTabs(id: lost, name: "Lost", of: PlaceSpaces())
        try lostKey.lock(JSONEncoder().encode(list), of: lost).write(to: left)
        let mac = OtherMacs.of(rig.app), own = lists.appending(path: mac.id + ".tabs")

        // Beside one that can't be read, a right code is still right, and a wrong one says what is the matter.
        let broken = lists.appending(path: "00000000-0000-4000-8000-000000000000.tabs")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        await mac.use(folder)
        #expect(mac.needsCode && mac.key == nil && !FileManager.default.fileExists(atPath: own.path))
        #expect(await !mac.enter(TabsKey().code))
        #expect(mac.problem != nil)
        #expect(await mac.enter(lostKey.code))
        #expect(mac.problem == nil && !mac.needsCode && mac.macs.map(\.id) == [lost])
        try FileManager.default.removeItem(at: broken)

        // Off and on again, only the lost Mac's list is there, and no Mac has its code.
        await mac.use(nil)
        await mac.use(folder)
        #expect(mac.needsCode && mac.key == nil)
        await mac.startAnew()
        #expect(mac.key != nil && mac.key != lostKey && FileManager.default.fileExists(atPath: own.path))

        // The Mac whose code it needed left before it was entered: this one begins.
        await mac.use(nil)
        await mac.use(folder)
        #expect(mac.needsCode)
        try FileManager.default.removeItem(at: left)
        await mac.read()
        #expect(!mac.needsCode && mac.key == nil)
        mac.soon.flush()
        #expect(try await waitFor { mac.key != nil && FileManager.default.fileExists(atPath: own.path) })

        // What can't be written is said, also once it was read. Turned off meanwhile, nothing of it stays.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lists.path)
        rig.place.tabs.open("https://new.example/", inFront: false)
        await mac.write()
        await mac.read()
        #expect(mac.problem != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lists.path)
        await mac.write()
        #expect(mac.problem == nil)
        let code = try #require(mac.key).code
        async let entering = mac.enter(code)
        await mac.use(nil)
        _ = await entering
        #expect(try TabsKey.kept(mac.id) == nil && !FileManager.default.fileExists(atPath: own.path))
    }
}
