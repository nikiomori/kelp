import AppKit
import Core
import CorePhone
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The browser's tabs on a phone, read from what the browser itself keeps, and a link the phone sends.

private func page(_ name: String, _ change: (inout PlaceTabs.Page) -> Void = { _ in }) -> PlaceTabs.Page {
    var page = PlaceTabs.Page(id: name, address: "https://\(name).example/", title: name)
    change(&page)
    return page
}
@MainActor private func spaces(_ all: [PlaceSpaces.Space]) -> PlaceSpaces {
    var made = PlaceSpaces()
    (made.spaces, made.current) = (all, all[0].id)
    return made
}

/// Private tabs, locked spaces and what is no web page stay here. Pinned ones and those in folders come first, by the
/// name the user gave them.
@MainActor @Test func aPhoneSeesNoPrivateOrLockedTabs() throws {
    let home = PlaceSpaces.Space(
        id: "home", name: "Home", icon: "house",
        tabs: PlaceTabs(pages: [
            page("kept") { $0.pinnedAt = $0.address }, page("tile") { ($0.tile, $0.name) = (true, "Mail") },
            page("loose"), page("untitled") { $0.title = "" }, page("blank") { $0.address = PlaceTabs.blank },
            page("file") { $0.address = "file:///Users/me/taxes.html" },
            page("listed") { ($0.project, $0.pinnedAt) = ("p", $0.address) },
            page("opened") { ($0.project, $0.pinnedAt, $0.seen) = ("p", $0.address, .now) }
        ]))
    let locked = PlaceSpaces.Space(
        id: "bank", name: "Bank", icon: "star", tabs: PlaceTabs(pages: [page("bank")]), locks: true)
    let hidden = PlaceSpaces.Space(
        id: "private", name: "Private", icon: "star", tabs: PlaceTabs(pages: [page("secret")]), isPrivate: true)
    let sent = try PhoneTabs(JSONValue.from(spaces([home, locked, hidden])))
    #expect(sent.spaces.map(\.name) == ["Home"])
    #expect(sent.spaces[0].pinned.map(\.title) == ["Mail", "kept", "opened"])
    #expect(sent.spaces[0].open.map(\.title) == ["loose", "untitled.example"])
}

/// A link opens in its site's space, else in the one that shows, but never where the phone wouldn't see it.
@MainActor @Test func aPhonesLinkOpensInASpaceItSees() {
    func space(_ id: String, locks: Bool? = nil, isPrivate: Bool? = nil) -> PlaceSpaces.Space {
        PlaceSpaces.Space(id: id, name: id, icon: "star", isPrivate: isPrivate, locks: locks)
    }
    var all = spaces([space("home"), space("work"), space("bank", locks: true), space("private", isPrivate: true)])
    all.rules = ["harbor.example": "home", "bank.example": "bank"]
    for (current, address, there) in [
        ("work", "https://harbor.example/", "home"), ("work", "https://tide.example/", "work"),
        ("home", "https://bank.example/", "home"), ("bank", "https://tide.example/", "work"),
        ("private", "https://tide.example/", "work")
    ] {
        all.current = current
        #expect(all.spaceForPhone(address) == there, "\(address) from \(current)")
    }
}

extension OneAtATime {
    /// It comes behind the tab in front, also while the browser wasn't opened yet, or before Kelp has read which tabs
    /// there are.
    @MainActor @Test(.timeLimit(minutes: 1), arguments: [(true, true), (false, true), (false, false)])
    func aPhonesLinkComesBehind(opened: Bool, known: Bool) async throws {
        let rig = try await AppRig(files: [:]), app = rig.app
        defer { rig.done() }
        if known { await app.uiState.load() }
        let place = opened ? BrowserPlace(app) : nil
        var home = spaces([
            PlaceSpaces.Space(id: "home", name: "Home", icon: "house", tabs: PlaceTabs(pages: [page("front")]))
        ])
        home.tabs.front = "front"
        if let place {
            place.all = home
        } else {
            #expect(try await app.call(StateSet(key: BrowserPlace.key, value: .from(home))) != nil)
            if known { await app.uiState.load() }
        }
        for address in ["file:///etc/passwd", "https://sent.example/"] {
            BrowserPlace.opened(onPhone: PhoneLinkEvent(url: address), app)
        }
        if !known {
            #expect(BrowserPlace.kept(app) == nil)   // written now, it would take the place of all the tabs
            await app.uiState.load()
        }
        #expect(try await waitFor { (place?.all ?? BrowserPlace.kept(app))?.tabs.pages.count == 2 })
        let all = try #require(place?.all ?? BrowserPlace.kept(app))
        #expect(Set(all.tabs.pages.map(\.address)) == ["https://front.example/", "https://sent.example/"])
        #expect(all.tabs.front.map { all.tabs[$0]?.address } != "https://sent.example/")
    }
}
