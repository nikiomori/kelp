import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A space that is the same on several Macs: what each takes from the others' lists, and that no tab is lost by it.

/// A Mac with its spaces. What it changes is noted at the moment given, and it reads another's list as from its file.
private struct Mac {
    let id = UUID().uuidString
    var all: PlaceSpaces, open: Set<String> = []
    var space: PlaceSpaces.Space { all.spaces[0] }
    var tabs: PlaceTabs { space.tabs }

    init(_ all: PlaceSpaces = PlaceSpaces()) {
        self.all = all
        for index in all.spaces.indices { self.all.spaces[index].times = SpaceTimes() }
    }
    mutating func change(_ at: Double, _ change: (inout PlaceTabs) -> Void) {
        changeAll(at) { change(&$0.spaces[0].tabs) }
    }
    mutating func changeAll(_ at: Double, _ change: (inout PlaceSpaces) -> Void) {
        let old = all
        change(&all)
        for index in all.spaces.indices {
            all.spaces[index].note(since: old.spaces[index], at: Date(timeIntervalSinceReferenceDate: at))
        }
    }
    /// Whatever it reads, no tab is lost or doubled, and what is in front stays there as it is.
    mutating func read(_ other: Mac) throws {
        let before = all, list = MacTabs(id: other.id, name: "Other", of: other.all)
        let spaces = try #require(try MacTabs(JSONEncoder().encode(list), named: other.id)).spaces
        all.take(spaces, open: open)
        #expect(Self.ids(before).isSubset(of: Self.ids(all)), "lost \(Self.ids(before).subtracting(Self.ids(all)))")
        let listed = all.pages.map(\.id), closed = all.spaces.flatMap { $0.tabs.closed.map(\.id) }
        #expect(Set(listed).count == listed.count && Set(listed).isDisjoint(with: closed))
        for (old, new) in zip(before.spaces, all.spaces) where old.tabs.front != nil {
            #expect(new.tabs.front == old.tabs.front)
            #expect(new.tabs[new.tabs.front]?.address == old.tabs[old.tabs.front]?.address)
        }
    }
    /// The tabs there are, also closed. A folder of news that is back gets its articles from the site.
    private static func ids(_ all: PlaceSpaces) -> Set<String> {
        var pages: [PlaceTabs.Page] = []
        for space in all.spaces {
            pages += space.tabs.pages + space.tabs.closed
            for folder in space.tabs.closedFolders ?? [] { pages += folder.pages }
        }
        return Set(pages.filter { $0.project == nil }.map(\.id))
    }
    var kept: [String] {
        let kept = space.kept   // made anew each time it is asked for
        return space.sequence.filter { kept[$0] != nil }
    }
    /// The names of what is kept, from the top, with what is in a folder after it.
    var names: [String] { kept.map { tabs.group($0)?.name ?? String(tabs[$0]?.pinnedAt?.last ?? "?") } }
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
    #expect(one.tabs[a]?.name == "Post" && two.tabs[a]?.name == "Post")
    #expect(!two.tabs.pages.contains { $0.address == "https://loose.example/" })   // each Mac's own
    #expect(two.tabs.pages.contains { $0.address == "https://own.example/" })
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
    #expect(two.names.isEmpty && two.tabs[b]?.loose == true)
    #expect(two.tabs.closed.map(\.id) == [a] && two.tabs.closedFolders?.first?.pages.map(\.id) == [c])

    two.change(4) { $0.reopen([ids["Trip"] ?? ""], inFront: false) }
    try one.read(two)
    #expect(one.names == ["Trip", "c"] && one.tabs.closedFolders?.isEmpty == true)
    one.change(5) { $0.reopen([a], inFront: false) }
    try two.read(one)
    #expect(Set(two.names) == ["a", "Trip", "c"] && two.tabs.closed.isEmpty)
    #expect(two.tabs.pages.filter { $0.id == a }.count == 1)
}

/// A folder closed here and renamed on another Mac is back without its tabs, which are in Closed Tabs.
@Test func aFolderThatIsBackLosesNoTab() throws {
    var (one, two, ids) = try twoMacs()
    let trip = try #require(ids["Trip"]), c = try #require(ids["c"])
    two.change(2) { $0.close(folder: trip) }
    one.change(3) { $0.change(group: trip) { $0.name = "Journey" } }
    try two.read(one)
    #expect(two.names == ["a", "b", "Journey"] && two.tabs.closed.map(\.id) == [c])
    two.change(4) { $0.reopen() }
    #expect(two.names == ["a", "b", "Journey", "c"])
}

/// A tab moved to another space isn't there twice, also when another Mac changed it in the first one.
@Test func aMovedTabIsInOneSpace() throws {
    var first = PlaceSpaces(), ids: [String] = []
    for name in ["a", "b", "c"] {
        ids.append(first.tabs.open("https://\(name).example/"))
        first.tabs.pin(ids.last ?? "")
    }
    first.add("Work")
    let home = first.spaces[0].id, work = first.spaces[1].id
    first.tabs.open("https://front.example/")   // one in front would stay
    first.send(ids[2], to: work)
    var one = Mac(first), two = Mac(first)
    one.changeAll(2) { $0.send(ids[2], to: home) }
    one.changeAll(2) { $0.send(ids[0], to: work) }
    one.changeAll(2) { $0.send(ids[1], to: work) }
    two.change(3) { $0.name(ids[1], "Mine") }
    try two.read(one)
    try one.read(two)
    #expect(two.all.space(of: ids[0]) == 1 && one.all.space(of: ids[0]) == 1)
    #expect(two.all.space(of: ids[2]) == 0 && one.all.space(of: ids[2]) == 0)
    #expect(two.all.space(of: ids[1]) == 0 && one.all.space(of: ids[1]) == 1)
}

/// An order made on one Mac isn't undone by a tab pinned on another, and what another Mac closed isn't what Reopen
/// Closed Tab brings back before what the user closed here.
@Test func smallChangesStaySmall() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), b = try #require(ids["b"])
    one.change(2) { $0.move(b, to: .shelf(0)) }
    two.change(3) { $0.pin($0.open("https://d.example/d")) }
    try one.read(two)
    try two.read(one)
    #expect(one.names == ["b", "a", "Trip", "c", "d"] && two.names == one.names)

    two.change(4) { $0.front = $0.pages.first { $0.loose }?.id }
    one.change(5) { $0.close(a) }
    let own = two.all.spaces[0].tabs.open("https://own.example/2", inFront: false)
    two.all.spaces[0].tabs.close(own)
    try two.read(one)
    #expect(two.tabs.closedLast == [own, a])
}

/// A tab that went on from its page stays where it is, whatever another Mac changes, and so does an article in front.
@Test func whatIsBeingReadStays() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), b = try #require(ids["b"]), c = try #require(ids["c"]), news = UUID().uuidString
    two.change(2) { $0.front = c }
    two.change(2) { tabs in tabs.index(a).map { tabs.pages[$0].address = "https://a.example/thread/42" } }
    one.change(3) { $0.name(a, "Mail") }
    for id in [b, c] {
        one.change(3) { tabs in tabs.index(id).map { tabs.pages[$0].pinnedAt = "https://b.example/B" } }
    }
    one.change(3) {
        $0.groups.append(.init(id: news, name: "News", live: .init(feed: .init(url: "https://n.example/"))))
    }
    try two.read(one)
    #expect(two.tabs[a]?.address == "https://a.example/thread/42" && two.tabs[a]?.name == "Mail")
    #expect(two.tabs[b]?.address == "https://b.example/B")   // that one stood at its page
    #expect(two.tabs[c]?.address == "https://c.example/c" && two.tabs[c]?.pinnedAt == "https://b.example/B")

    let articles = ["1", "2"].map { name in
        let address = "https://n.example/\(name)"
        return PlaceTabs.Page(
            id: name, address: address, group: news, pinnedAt: address, project: "https://n.example/")
    }
    two.change(4) { $0.pages += articles }
    two.change(4) { $0.front = "1" }
    one.change(5) { $0.close(folder: news) }
    try two.read(one)
    #expect(two.tabs.front == "1" && two.tabs["1"]?.loose == true && two.tabs.group(news) == nil)
    #expect(two.tabs["2"] == nil && two.tabs.closedFolders?.first?.pages.map(\.id) == ["2"])

    // Back, it asks the site for its articles, but for those put away here.
    two.all.spaces[0].tabs.closedFolders?[0].pages = []
    one.change(6) { $0.reopen([news], inFront: false) }
    try two.read(one)
    #expect(two.tabs.group(news) != nil && two.tabs.closed.isEmpty)
}

/// A tab that another Mac closed and brought back has here what it had: where it went on, and the note beside it.
@Test func aTabThatIsBackIsAsItWas() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), trip = try #require(ids["Trip"]), news = UUID().uuidString
    two.change(2) { tabs in
        tabs.index(a).map { tabs.pages[$0].address = "https://a.example/thread/42" }
        tabs.set(beside: "note", on: a)
    }
    one.change(2) {
        $0.groups.append(.init(id: news, name: "News", live: .init(feed: .init(url: "https://n.example/"))))
    }
    try two.read(one)
    two.change(2) { tabs in
        let at = "https://n.example/1"
        tabs.pages.append(.init(id: "1", address: at, group: news, pinnedAt: at, project: "https://n.example/"))
        tabs.pages.append(
            .init(id: "2", address: at + "2", group: news, pinnedAt: at + "2", project: "https://n.example/"))
        tabs.tidy()
        tabs.close("1")   // put away
    }
    one.change(3) { $0.close(a) }
    for folder in [trip, news] { one.change(3) { $0.close(folder: folder) } }
    try two.read(one)
    #expect(two.names == ["b"])
    one.change(4) { $0.reopen([a, trip, news], inFront: false) }
    try two.read(one)
    #expect(Set(two.names) == ["a", "b", "Trip", "c", "News"])
    #expect(two.tabs[a]?.address == "https://a.example/thread/42" && two.tabs[a]?.beside == "note")
    #expect(two.tabs.group(news)?.live?.feed?.gone == ["https://n.example/1"])
    #expect(two.tabs.closed.map(\.id) == ["1"])   // the other article isn't closed, it's the folder's again
}

/// A tab pinned anew stands where it was pinned last, on each Mac.
@Test func aTabPinnedAnewStandsLast() throws {
    var (one, two, ids) = try twoMacs()
    for name in ["a", "b"] {   // whichever id comes first
        let id = try #require(ids[name])
        two.change(2) { $0.move(id, to: .loose(0)) }
        two.change(3) { $0.pin(id) }
        try one.read(two)
        try two.read(one)
        #expect(two.names.last == name && one.names == two.names)
    }
}

/// Thousands of tabs, as bookmarks brought along are, don't hold Kelp up: it reads each time it comes forward.
@Test func manyTabsAreReadAtOnce() throws {
    var one = Mac()
    one.change(1) { tabs in
        tabs.pages += (1...1900).map { name in
            let address = "https://\(name).example/"
            return .init(id: UUID().uuidString, address: address, pinnedAt: address)
        }
        tabs.tidy()
    }
    var two = Mac(PlaceSpaces())
    let clock = ContinuousClock()
    two.all.spaces[0] = .init(id: one.space.id, name: "Home", icon: "house", times: SpaceTimes())
    try two.read(one)
    #expect(clock.measure { two.all.take([one.space], open: []) } < .seconds(3))   // 0.2 as it is
    #expect(two.kept.count == 1900)
}

/// However much another Mac closed, all of it is in Closed Tabs, and a folder it took from around its tabs isn't.
@Test func muchClosedElsewhereIsAllThere() throws {
    var (one, two, ids) = try twoMacs()
    var folders: [String] = []
    one.change(2) { tabs in
        for name in 1...12 {
            folders.append(tabs.makeGroup("\(name)", with: [tabs.open("https://\(name).example/", inFront: false)]))
        }
        for name in 1...60 { tabs.pin(tabs.open("https://\(name).example/p", inFront: false)) }
    }
    try two.read(one)
    one.change(3) { tabs in
        for folder in folders { tabs.close(folder: folder) }
        tabs.close(tabs.pages.filter { $0.address.hasSuffix("/p") }.map(\.id))
        tabs.ungroup(ids["Trip"] ?? "")
    }
    try two.read(one)
    #expect(two.names == ["a", "b", "c"] && two.tabs.closed.count == 60)
    #expect(two.tabs.closedFolders?.map(\.folder.id).sorted() == folders.sorted())

    // Then the list is as short as ever, without those closed first.
    let last = two.all.spaces[0].tabs.open("https://last.example/", inFront: false)
    two.all.spaces[0].tabs.closed.insert(.init(id: "own", address: "https://own.example/", left: .now), at: 0)
    two.all.spaces[0].tabs.close([ids["a"] ?? "": Date(timeIntervalSinceReferenceDate: 4)])
    two.all.spaces[0].tabs.close(last)
    #expect(two.tabs.closed.count == 50 && Set(two.tabs.closed.map(\.id)).isSuperset(of: ["own", last, ids["a"] ?? ""]))
}

/// A tab pinned at a file is this Mac's: the others keep the page it was pinned at, until it is closed here.
@Test func aTabPinnedAtAFileStaysHere() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"])
    func pin(_ tabs: inout PlaceTabs) { tabs.index(a).map { tabs.pages[$0].pinnedAt = "file:///Users/me/a" } }
    one.change(2) { pin(&$0) }
    try two.read(one)
    try one.read(two)
    #expect(two.tabs[a]?.pinnedAt == "https://a.example/a" && one.tabs[a]?.pinnedAt == "file:///Users/me/a")
    one.change(3) { $0.close(a) }
    try two.read(one)
    #expect(two.tabs[a] == nil && two.tabs.closed.map(\.id) == [a])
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
    #expect(two.tabs.closed.map(\.id) == [c])
}

/// A space that is only on this Mac, or locks, takes and gives nothing, nor does a list with times to come.
@Test func onlyWhatIsSharedMoves() throws {
    var (one, two, ids) = try twoMacs()
    let a = try #require(ids["a"]), was = two.all
    one.change(2) { $0.name(a, "Mail") }
    two.all.spaces[0].times = nil
    try two.read(one)
    #expect(two.tabs == was.spaces[0].tabs)
    two.all.spaces[0].times = was.spaces[0].times
    two.all.spaces[0].locks = true
    try two.read(one)
    #expect(two.tabs == was.spaces[0].tabs)

    two.all.spaces[0].locks = nil
    one.change(9e9) { $0.name(a, "Never") }   // a clock that is years ahead
    try two.read(one)
    #expect(two.tabs[a]?.name == nil)
    let soon = Date.now.timeIntervalSinceReferenceDate + 3600   // an hour ahead: what changes later still wins
    two.change(soon) { $0.name(a, "Ahead") }
    try one.read(two)
    #expect(one.tabs[a]?.name == "Ahead")
    one.change(soon - 1800) { $0.name(a, "After") }
    try two.read(one)
    #expect(two.tabs[a]?.name == "After")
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

/// Three Macs change whatever, and read each other whenever. Once they have all read, they have the same, and reading
/// once more changes nothing. With two spaces that tabs move between, one may stay where each Mac has it.
@Test(arguments: 0..<60) func macsEndUpTheSame(seed: Int) throws {
    var dice = Dice(state: UInt64(seed)), first = PlaceSpaces()
    let moves = seed % 2 == 1
    if moves { first.add("Work") }
    var macs = [Mac(first), Mac(first), Mac(first)]
    for step in 1...80 {
        let index = Int.random(in: 0..<3, using: &dice), other = (index + Int.random(in: 1..<3, using: &dice)) % 3
        // Now and then two change at the same moment.
        macs[index].changeAll(Double(step / 2)) { someChange(&$0, step, moves, &dice) }
        macs[index].open = Set([macs[index].all.pages.randomElement(using: &dice)?.id].compactMap(\.self))
        if step % 3 == 0 { try macs[index].read(macs[other]) }
    }
    func readAll() throws {
        for index in 0..<3 { for other in 0..<3 where other != index { try macs[index].read(macs[other]) } }
    }
    for _ in 0..<6 { try readAll() }
    let done = macs.map(\.all)
    try readAll()
    #expect(macs.map(\.all) == done)
    guard !moves else { return }
    #expect(macs[1].space.kept == macs[0].space.kept && macs[2].space.kept == macs[0].space.kept)
    #expect(macs[1].kept == macs[0].kept && macs[2].kept == macs[0].kept)
}

/// One change as a user makes it, to a tab and a folder picked at random.
private func someChange(_ all: inout PlaceSpaces, _ step: Int, _ moves: Bool, _ dice: inout Dice) {
    let at = moves ? Int.random(in: 0..<2, using: &dice) : 0, to = Int.random(in: 0..<4, using: &dice)
    var tabs = all.spaces[at].tabs
    let page = tabs.pages.randomElement(using: &dice)?.id ?? "", folder = tabs.groups.randomElement(using: &dice)?.id
    switch Int.random(in: 0..<(moves ? 17 : 14), using: &dice) {
    case 0, 1: tabs.pin(tabs.open("https://\(step).example/"), tile: to == 0)
    case 2: tabs.makeGroup("Folder \(step)", with: [page])
    case 3: folder.map { tabs.move(page, to: .folder($0, to)) }
    case 4: tabs.move(page, to: .shelf(to))
    case 5: tabs.move(page, to: .tile(to))
    case 6: tabs.name(page, "Name \(step)")
    case 7: tabs.close(page)
    case 8: folder.map { to < 2 ? tabs.close(folder: $0) : tabs.ungroup($0) }
    case 9: tabs.move(page, to: .loose(0))
    case 10: tabs.reopen()
    case 11: folder.map { id in tabs.change(group: id) { $0.name = "Folder \(step)" } }
    case 12:
        let feed = "https://\(step).example/feed", news = UUID().uuidString, article = "https://\(step).example/news"
        tabs.groups.append(.init(id: news, name: "News", live: .init(feed: .init(url: feed))))
        tabs.pages.append(
            .init(id: UUID().uuidString, address: article, group: news, pinnedAt: article, project: feed))
        tabs.tidy()
    case 13: folder.map { tabs.move($0, to: .shelf(to)) }
    case 14: tabs.pages.randomElement(using: &dice).map { _ = tabs.split(page, with: $0.id) }
    case 15:
        all.spaces[at].tabs = tabs
        return all.send(page, to: all.spaces[1 - at].id)
    default:
        all.spaces[at].tabs = tabs
        return folder.map { all.send(folder: $0, to: all.spaces[1 - at].id) } ?? ()
    }
    all.spaces[at].tabs = tabs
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
        #expect(await mine.enter(try #require(theirs.key).code))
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

        // What came from there isn't a change made here.
        #expect(here.place.all.space(home)?.times == there.place.all.space(home)?.times)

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

        // Nor is a name both gave at the same moment, of which the same one stays on each.
        let mail = try #require(here.place.tabs.pages.first { $0.address == "https://mail.example/" }).id
        there.place.tabs.name(mail, "A")
        await theirs.write()
        await mine.read()
        BrowserPlace.change(there.app, taken: true) { $0.change(home) { $0.tabs.name(mail, "B") } }
        await theirs.write()
        await mine.read()
        #expect(here.place.tabs[mail]?.name == "B")
        #expect(here.place.all.space(home)?.times == there.place.all.space(home)?.times)

        // One that sleeps here is open too.
        here.place.asleep[mail] = { [app = here.app] in BrowserTab(uri: "https://mail.example/", app: app) }
        there.place.tabs.close(mail)
        await theirs.write()
        await mine.read()
        #expect(here.place.tabs[mail]?.loose == true)
        await mine.write()
        await theirs.read()
        #expect(theirs.pages.contains { $0.address == "https://mail.example/" })

        there.place.setLock(of: home, to: true)   // refused: it's the only one
        there.place.all.add("Open")
        there.place.setLock(of: home, to: true)
        #expect(there.place.all.space(home)?.times == nil)
        #expect(theirs.pages.isEmpty)   // nor are its tabs found in another Mac's list
    }
}
