import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A space with logins of its own: which store its pages use, and what happens to open ones when that changes.

extension BrowserTab { fileprivate var store: UUID? { web.configuration.websiteDataStore.identifier } }

/// Only a tab whose logins changed has to load again: one that moved to other logins, or whose space got its own.
@Test func tabsAreSignedOutWhenTheirLoginsChange() {
    var all = PlaceSpaces()
    let home = all.current, page = all.tabs.open("https://a.example/"), other = all.tabs.open("https://b.example/")
    all.add("Work")
    let work = all.current, there = all.tabs.open("https://c.example/")
    let was = all
    #expect(all.logins(of: work) == nil)
    all.send(page, to: work)
    #expect(all.signedOut(since: was) == [])   // both spaces share their logins
    all = was
    all.change(work) { $0.ownLogins = true }
    #expect(all.logins(of: work)?.uuidString == work && all.logins(of: home) == nil)
    #expect(all.signedOut(since: was) == [there])
    let apart = all
    all.send(page, to: work)
    all.tabs.open("https://new.example/")
    #expect(all.signedOut(since: apart) == [page] && all.space(of: other) == 0)
    all.change(work) { $0.ownLogins = nil }
    #expect(Set(all.signedOut(since: apart)) == [there])   // the one that moved is back with the logins it had
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserSpaceLogins {
        @Test(.timeLimit(minutes: 1)) func aSpaceKeepsItsLoginsApart() async throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            let shared = try #require(place.front as? BrowserTab), home = place.all.current
            place.all.add("Work")
            let work = place.all.current, id = try #require(place.tabs.front)
            let before = try #require(place.live[id])
            #expect(before.store == shared.store)
            place.all.change(work) { $0.ownLogins = true }
            let after = try #require(place.live[id])
            #expect(after !== before && after.store?.uuidString == work && place.front === after)
            #expect(place.live.values.contains { $0 === shared })   // the others go on as they were
            // The list of passwords a page leads to is of the logins it has.
            #expect(shared.passwords == "passwords:" && UUID(uuidString: TabURI.body(after.passwords)) == after.store)
            place.look(at: "about:blank#look")
            #expect(place.glance?.page.store?.uuidString == work)
            place.closeGlance()

            // A small window's page goes back to the space whose logins it has.
            rig.app.settings.set(SettingKeys.smallWindow, true)
            defer { rig.app.settings.set(SettingKeys.smallWindow, false) }
            place.open(fromApp: "about:blank#usual")
            #expect(place.openAlone("about:blank#small"))
            let small = try #require(place.small.last)
            place.all.current = home
            place.keep(small)
            #expect(place.all.current == work && (place.front as? BrowserTab)?.store?.uuidString == work)

            // Moved, a tab loads again with the logins of where it is, asleep or not.
            let moved = try #require(place.tabs.front)
            place.all.send(moved, to: home)
            #expect(place.live[moved] == nil)
            place.all.current = home
            place.tabs.front = moved
            #expect(place.live[moved]?.store == shared.store)

            let store = try #require(UUID(uuidString: work))
            #expect(await WKWebsiteDataStore.allDataStoreIdentifiers.contains(store))
            await place.delete(space: work)
            #expect(place.all.space(work) == nil && place.live[id] == nil)
            await place.delete(space: home)   // the last one stays
            #expect(place.all.space(home) != nil)
        }

        /// Its menu says whether a space has them; the private one has no choice.
        @Test func theSpacesMenuSaysWhoseLoginsItHas() throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            func item(_ space: String) -> NSMenuItem? {
                place.side.menu(ofSpace: space)?.items.first { $0.title == "Logins of Its Own" }
            }
            let home = place.all.current
            #expect(item(home)?.state == .off)
            place.all.change(home) { $0.ownLogins = true }
            #expect(item(home)?.state == .on)
            place.all.openPrivate()
            #expect(item(place.all.current) == nil)
        }
    }
}
