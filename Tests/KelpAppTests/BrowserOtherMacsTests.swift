import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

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
    all.add("Bank")
    all.tabs.open("https://secret5.example/")
    all.change(all.current) { $0.locks = true }
    all.add("Empty")
    all.openPrivate()
    all.tabs.open("https://secret6.example/")

    let list = MacTabs(id: UUID().uuidString, name: "Studio", of: all)
    #expect(list.spaces.map(\.id) == [home])
    let tabs = try #require(list.spaces.first).tabs
    #expect(tabs.pages.map(\.address) == ["https://a.example/page"] && tabs.groups.map(\.id) == [folder])
    #expect(tabs.pages[0].group == folder)
    let written = try String(decoding: JSONEncoder().encode(list), as: UTF8.self)
    #expect(!written.contains("secret"), "\(written)")
}

/// A file there can be anyone's: an address that isn't a web page's, or an id that isn't one, brings nothing in.
@Test func aStrangersListBringsOnlyPages() throws {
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
    #expect(try MacTabs(file(page, "https://a.example/", id: "../x"), named: "../x") == nil)
    #expect(throws: (any Error).self) { try MacTabs(Data("{}".utf8), named: id) }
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
    #expect(copy.tabs[copy.tabs.front]?.address == was.tabs[was.tabs.front]?.address)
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
        #expect(mine.pages.map(\.address).contains("https://tide.example/table"))
        #expect(
            here.place.commandRows("tide").contains {
                if case .visited("https://tide.example/table", _) = $0 { true } else { false }
            })

        // What changes there is written once it's still, and read here as Kelp comes forward.
        there.place.tabs.open("https://later.example/", inFront: false)
        theirs.soon.flush()
        #expect(
            try await waitFor {
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
                return mine.pages.contains { $0.address == "https://later.example/" }
            })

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
        await mine.read()
        #expect(mine.macs.isEmpty)

        // The choice is kept, and a folder that went away is said, not made anew.
        #expect(here.app.uiState[OtherMacs.key] != nil)
        try FileManager.default.removeItem(at: folder)
        await mine.write()
        #expect(mine.problem != nil && !FileManager.default.fileExists(atPath: folder.path))
    }
}
