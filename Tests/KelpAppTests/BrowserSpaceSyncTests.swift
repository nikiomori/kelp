import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// A space that is the same on several Macs: what each takes from the others' lists, and that no tab is lost by it.

/// A Mac with its spaces. What it changes is noted at the moment given, and it reads another's list as from its file.
private struct Mac {
    let id = UUID().uuidString
    var all: PlaceSpaces, open: Set<String> = []
    var space: PlaceSpaces.Space { all.spaces[0] }
    var kept: [String] { space.sequence.filter { space.kept[$0] != nil } }

    init(_ all: PlaceSpaces = PlaceSpaces()) {
        self.all = all
        self.all.spaces[0].times = SpaceTimes()
    }
    mutating func change(_ at: Double, _ change: (inout PlaceTabs) -> Void) {
        let old = space
        change(&all.spaces[0].tabs)
        all.spaces[0].note(since: old, at: Date(timeIntervalSinceReferenceDate: at))
    }
    mutating func read(_ other: Mac) throws {
        let list = MacTabs(id: other.id, name: "Other", of: other.all)
        let spaces = try #require(try MacTabs(JSONEncoder().encode(list), named: other.id)).spaces
        all.take(spaces, open: open)
    }
    /// The names of what is kept, from the top, with what is in a folder after it.
    var names: [String] { kept.map { space.tabs.group($0)?.name ?? String(space.tabs[$0]?.address.last ?? "?") } }
}

/// Two Macs with the same three pinned tabs, a to c, of which c is in a folder.
private func twoMacs() throws -> (Mac, Mac, [String: String]) {
    var one = Mac(), ids: [String: String] = [:]
    one.change(1) { tabs in
        for name in ["a", "b", "c"] {
            ids[name] = tabs.open("https://\(name).example/\(name)")
            ids[name].map { tabs.pin($0) }
        }
        ids["Trip"] = tabs.makeGroup("Trip", with: [ids["c"] ?? ""])
    }
    var two = Mac(one.all)
    two.all.spaces[0].tabs = PlaceTabs()
    two.all.spaces[0].tabs.open("https://own.example/")
    try two.read(one)
    #expect(two.names == one.names && one.names == ["a", "b", "Trip", "c"])
    return (one, two, ids)
}

@Test func whatBothChangedIsKept() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), b = try #require(ids["b"])
    one.change(2) { $0.name(a, "Mail") }
    one.change(3) { $0.pin($0.open("https://d.example/d")) }
    one.change(4) { $0.open("https://loose.example/") }
    two.change(5) { $0.name(a, "Post") }   // later than Mail
    two.change(6) { $0.move(b, to: .shelf(0)) }
    try one.read(two)
    try two.read(one)
    try one.read(two)
    #expect(one.names == two.names && Set(one.names) == ["a", "b", "Trip", "c", "d"] && one.names.first == "b")
    #expect(one.space.tabs[a]?.name == "Post" && two.space.tabs[a]?.name == "Post")
    #expect(!two.space.tabs.pages.contains { $0.address == "https://loose.example/" })   // each Mac's own
    #expect(two.space.tabs.pages.contains { $0.address == "https://own.example/" })
    #expect(one.all.spaces[0].times == two.all.spaces[0].times)
}

/// What another Mac closes is in Closed Tabs, a page that is open here stays, and what comes back does so on both.
@Test func whatAnotherMacClosedIsNotLost() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), b = try #require(ids["b"]), c = try #require(ids["c"])
    two.open = [b]
    one.change(2) { $0.close([a, b]) }
    one.change(3) { $0.close(folder: ids["Trip"] ?? "") }
    try two.read(one)
    #expect(two.names.isEmpty && two.space.tabs[b]?.loose == true)
    #expect(two.space.tabs.closed.map(\.id) == [a] && two.space.tabs.closedFolders?.first?.pages.map(\.id) == [c])

    two.change(4) { $0.reopen([ids["Trip"] ?? ""], inFront: false) }
    try one.read(two)
    #expect(one.names == ["Trip", "c"] && one.space.tabs.closedFolders?.isEmpty == true)
    one.change(5) { $0.reopen([a], inFront: false) }
    try two.read(one)
    #expect(Set(two.names) == ["a", "Trip", "c"] && two.space.tabs.closed.isEmpty)
    #expect(two.space.tabs.pages.filter { $0.id == a }.count == 1)
}

/// One Mac closes a folder while a tab is put in it on another: that tab stays, pinned, on both.
@Test func aFolderClosedElsewhereLeavesWhatWasPutInIt() throws {
    var (one, two, ids) = try twoMacs()
    let trip = try #require(ids["Trip"]), c = try #require(ids["c"])
    one.change(2) { $0.close(folder: trip) }
    two.change(3) { $0.move($0.open("https://d.example/d"), to: .folder(trip, 9)) }
    try two.read(one)
    try one.read(two)
    #expect(two.names == ["a", "b", "d"] && one.names == two.names)
    #expect(two.space.tabs.closed.map(\.id) == [c])
}

/// A space that is only on this Mac, or locks, takes and gives nothing, nor does a list with times to come.
@Test func onlyWhatIsSharedMoves() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), was = two.all
    one.change(2) { $0.name(a, "Mail") }
    two.all.spaces[0].times = nil
    try two.read(one)
    #expect(two.space.tabs == was.spaces[0].tabs)
    two.all.spaces[0].times = was.spaces[0].times
    two.all.spaces[0].locks = true
    try two.read(one)
    #expect(two.space.tabs == was.spaces[0].tabs)

    two.all.spaces[0].locks = nil
    one.change(9e9) { $0.name(a, "Never") }   // a clock that is years ahead
    try two.read(one)
    #expect(two.space.tabs[a]?.name == nil)
    let soon = Date.now.timeIntervalSinceReferenceDate + 3600   // an hour ahead: what changes later still wins
    two.change(soon) { $0.name(a, "Ahead") }
    try one.read(two)
    #expect(one.space.tabs[a]?.name == "Ahead")
    one.change(soon - 1800) { $0.name(a, "After") }
    try two.read(one)
    #expect(two.space.tabs[a]?.name == "After")
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {   // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Three Macs change whatever, and read each other whenever. Once they have all read, they have the same, reading once
/// more changes nothing, and every tab one of them lost by reading is still there or in Closed Tabs.
@Test(arguments: 0..<200) func macsEndUpTheSame(seed: Int) throws {
    var dice = Dice(state: UInt64(seed)), macs = [Mac(), Mac(), Mac()]
    for index in [1, 2] { macs[index].all = macs[0].all }
    for step in 1...60 {
        let index = Int.random(in: 0..<3, using: &dice), other = (index + Int.random(in: 1..<3, using: &dice)) % 3
        let tabs = macs[index].space.tabs
        let page = tabs.pages.randomElement(using: &dice)?.id ?? "", to = Int.random(in: 0..<4, using: &dice)
        let folder = tabs.groups.randomElement(using: &dice)?.id
        // Now and then two change at the same moment.
        macs[index].change(Double(step / 2)) { tabs in
            switch Int.random(in: 0..<12, using: &dice) {
            case 0, 1: tabs.pin(tabs.open("https://\(step).example/"), tile: to == 0)
            case 2: tabs.makeGroup("Folder \(step)", with: [page])
            case 3: folder.map { tabs.move(page, to: .folder($0, to)) }
            case 4: tabs.move(page, to: .shelf(to))
            case 5: tabs.move(page, to: .tile(to))
            case 6: tabs.name(page, "Name \(step)")
            case 7: tabs.close(page)
            case 8: folder.map { to < 2 ? tabs.close(folder: $0) : tabs.ungroup($0) }
            case 9: tabs.unpin(page)
            case 10: tabs.reopen()
            default: folder.map { tabs.move($0, to: .shelf(to)) }
            }
        }
        macs[index].open = [page]
        if to < 2 { try macs[index].read(macs[other], counting: true) }
    }
    for _ in 0..<4 {
        for index in 0..<3 { for other in 0..<3 where other != index { try macs[index].read(macs[other]) } }
    }
    let done = macs.map(\.all)
    for index in 0..<3 { for other in 0..<3 where other != index { try macs[index].read(macs[other]) } }
    #expect(macs.map(\.all) == done)
    #expect(macs[1].space.kept == macs[0].space.kept && macs[2].space.kept == macs[0].space.kept)
    #expect(macs[1].kept == macs[0].kept && macs[2].kept == macs[0].kept)
    for mac in macs { #expect(Set(mac.space.tabs.pages.map(\.id)).count == mac.space.tabs.pages.count) }
}

extension Mac {
    fileprivate mutating func read(_ other: Mac, counting: Bool) throws {
        let before = Set(space.tabs.pages.map(\.id))
        try read(other)
        let tabs = space.tabs, folders = (tabs.closedFolders ?? []).flatMap(\.pages)
        let there = Set((tabs.pages + tabs.closed + folders).map(\.id))
        #expect(before.isSubset(of: there), "lost \(before.subtracting(there))")
    }
}

extension OneAtATime {
    /// The user's way: switched on in the space's menu on one Mac, taken from that Mac's menu on the other.
    @Test(.timeLimit(minutes: 1)) func aSpaceIsTheSameOnTwoMacs() async throws {
        let here = try AskRig(), there = try AskRig()
        defer { for rig in [here, there] { rig.window.orderOut(nil) } }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mine = OtherMacs.of(here.app), theirs = OtherMacs.of(there.app), home = there.place.all.current
        there.place.tabs.pin(there.place.tabs.open("https://tide.example/table", inFront: false))
        func item(_ title: String, _ menu: NSMenu?) -> NSMenuItem? { menu?.items.first { $0.title == title } }
        #expect(item("Same on My Other Macs", there.place.side.menu(ofSpace: home)) == nil)   // no folder yet
        await theirs.use(folder)
        await mine.use(folder)
        func press(_ item: NSMenuItem?) throws {
            let item = try #require(item)
            #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        }
        try press(item("Same on My Other Macs", there.place.side.menu(ofSpace: home)))
        #expect(item("Same on My Other Macs", there.place.side.menu(ofSpace: home))?.state == .on)
        await theirs.write()
        await mine.read()
        func menu() -> NSMenu? { here.place.side.closedMenu().items.first { $0.title.hasPrefix("Tabs on ") }?.submenu }
        try press(item("Keep “Home” the Same Here", menu()))
        #expect(here.place.all.current == home && here.place.all.spaces.count == 2)
        #expect(here.place.tabs.pages.contains { $0.address == "https://tide.example/table" && $0.pinned })
        #expect(item("Keep “Home” the Same Here", menu()) == nil && item("Copy the Space “Home” Here", menu()) == nil)

        // A change goes there and back.
        here.place.tabs.pin(here.place.tabs.open("https://mail.example/", inFront: false))
        await mine.write()
        await theirs.read()
        #expect(there.place.tabs.pages.contains { $0.address == "https://mail.example/" && $0.pinned })
        let table = try #require(there.place.tabs.pages.first { $0.address == "https://tide.example/table" })
        there.place.tabs.close(table.id)
        await theirs.write()
        await mine.read()
        #expect(here.place.tabs[table.id] == nil && here.place.tabs.closed.contains { $0.id == table.id })

        there.place.setLock(of: home, to: true)   // refused: it's the only one
        there.place.all.add("Open")
        there.place.setLock(of: home, to: true)
        #expect(there.place.all.space(home)?.times == nil)
    }
}
