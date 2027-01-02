import AppKit
import Core
import CorePhone
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// A list of tabs that can't be read, as a newer Kelp wrote it, isn't saved over by the empty one that Kelp starts
/// with. It is back once it can be read, before the tabs opened meanwhile.
@MainActor @Test func tabsThatCantBeReadAreNotLost() throws {
    _ = testHome
    _ = NSApplication.shared   // the banner that says so looks for a window
    let app = AppModel(), newer = JSONValue.object(["spaces": .string("a later format")])
    let key = "browser.spaces", aside = "browser.spaces.unread"
    app.uiState[key] = newer
    let older = BrowserPlace(app)
    older.restore()
    #expect(older.all.pages.map(\.address) == [PlaceTabs.blank])
    #expect(app.uiState[aside] == newer && app.uiState[key] != newer)

    // Started again without a tab opened: the list still waits, and there is no more of it.
    BrowserPlace(app).restore()
    #expect(app.uiState[aside] == newer)

    // The newer Kelp is back, and reads what it wrote.
    older.tabs.open("http://localhost:9/meanwhile")
    var mine = PlaceSpaces()
    mine.tabs.open("http://localhost:9/mine")
    app.uiState[aside] = try .from(mine)
    let again = BrowserPlace(app)
    again.restore()
    let addresses = again.all.pages.map(\.address).filter { $0 != PlaceTabs.blank }
    #expect(addresses == ["http://localhost:9/mine", "http://localhost:9/meanwhile"])
    #expect(app.uiState[aside] == nil && BrowserPlace.kept(app)?.pages.count == again.all.pages.count)
}

/// Nor by what changes the tabs while the browser isn't open: a choice in Settings, an import, clearing the history.
@MainActor @Test(.timeLimit(minutes: 1)) func aChangeWithoutTheBrowserLosesNoTabs() async throws {
    _ = NSApplication.shared
    let rig = try await AppRig(), app = rig.app, newer = JSONValue.object(["spaces": .string("a later format")])
    defer { rig.done() }
    #expect(await app.call(StateSet(key: BrowserPlace.key, value: newer)) != nil)
    await app.uiState.load()
    BrowserPlace.change(app) { $0.unusedHours = 5 }
    #expect(app.uiState["browser.spaces.unread"] == newer && BrowserPlace.kept(app)?.unusedHours == 5)
}

/// Nor by a link from the phone.
@MainActor @Test(.timeLimit(minutes: 1)) func aPhonesLinkLosesNoTabs() async throws {
    _ = NSApplication.shared
    let rig = try await AppRig(), app = rig.app, newer = JSONValue.object(["spaces": .string("a later format")])
    defer { rig.done() }
    #expect(await app.call(StateSet(key: BrowserPlace.key, value: newer)) != nil)
    await app.uiState.load()
    BrowserPlace.opened(onPhone: PhoneLinkEvent(url: "https://sent.example/"), app)
    #expect(app.uiState["browser.spaces.unread"] == newer)
    #expect(BrowserPlace.kept(app)?.pages.map(\.address) == ["https://sent.example/"])
}
