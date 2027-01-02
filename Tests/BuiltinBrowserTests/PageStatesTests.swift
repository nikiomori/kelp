import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

@MainActor @Test func whereATabWasIsKeptAndForgotten() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "states-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let states = PageStates(folder: folder),
        one = PageStates.Kept(address: "https://a.b/", state: Data([1]), usedPassword: true)
    #expect(states.read("one") == nil)
    states.keep(one, of: "one")
    states.keep(one, of: "two")
    states.keep(one, of: "../out")   // another Mac's list names its tabs
    var large = one
    large.state = Data(count: PageStates.most + 1)
    states.keep(large, of: "large")
    #expect(states.read("one") == one && states.read("large") == nil && states.read("../out") == nil)
    #expect(PageStates(folder: folder).read("one") == one)   // the next start
    states.keep(only: ["two"])
    #expect(states.read("one") == nil && states.read("two") == one)

    // The last hour is cleared: what was written before it stays.
    states.keep(one, of: "one")
    states.finish()
    try FileManager.default.setAttributes(
        [.modificationDate: Date.now - 7200], ofItemAtPath: folder.appendingPathComponent("one.plist").path)
    states.forget(since: .now - 3600)
    #expect(states.read("one") == one && states.read("two") == nil)
    states.forget(since: .distantPast)
    #expect(states.read("one") == nil)
}

@Test func onlyTabsThatAreWrittenDownAreRemembered() {
    var all = PlaceSpaces()
    let open = all.tabs.open("https://open.example"), closed = all.tabs.open("https://closed.example")
    all.tabs.close(closed)
    all.add("Shut")
    let shut = all.tabs.open("https://shut.example")
    all.spaces[1].locks = true
    all.add("Private")
    let hidden = all.tabs.open("https://private.example")
    all.spaces[2].isPrivate = true
    #expect(all.remembered.isSuperset(of: [open, closed]) && all.remembered.isDisjoint(with: [shut, hidden]))
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageStatesTests {
        /// A tab reopened, and one opened by the next start of Kelp, has the pages behind it.
        @Test(.timeLimit(minutes: 1)) func aTabComesBackWithThePagesBehindIt() async throws {
            let (server, address) = try await serving { request in
                http("<title>\(request.contains("GET /two") ? "Two" : "One")</title>")
            }
            let rig = try AskRig(), place = rig.place, id = try #require(place.tabs.front)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                PageStates.of(rig.app).keep(only: [])
                for page in ["/", "/two"] { BrowserHistory.forget(address + page) }
            }
            for (path, title) in [("/", "One"), ("/two", "Two")] {
                rig.tab.load(address + path)
                #expect(try await waitFor { rig.tab.page.title == title && !rig.tab.web.isLoading })
            }
            #expect(try await waitFor { place.tabs[id]?.address == address + "/two" })
            rig.tab.usedSavedPassword = true
            place.finish(id)
            #expect(try await waitFor { place.live[id] == nil && place.tabs[id] == nil })
            place.reopen()
            let back = try #require(place.live[id])
            let isNew = back !== rig.tab, usedPassword = back.usedSavedPassword
            #expect(isNew && usedPassword)
            #expect(try await waitFor { back.page.title == "Two" && !back.web.isLoading })
            #expect(back.canGoBack && back.web.backForwardList.backItem?.title == "One")

            // The next start: the same tabs in a browser made anew.
            let next = BrowserPlace(rig.app)
            next.all = place.all
            next.restore()
            next.tabs = place.tabs
            var moved = try #require(next.tabs[id])
            let woken = try #require(next.kept(moved, in: next.all.current))
            #expect(woken.page.url?.path == "/two" && woken.usedSavedPassword)
            moved.address = "https://elsewhere.example/"   // another Mac's change
            #expect(next.kept(moved, in: next.all.current) == nil)

            BrowserHistory.clear(in: rig.app)
            #expect(PageStates.of(rig.app).read(id) == nil)
        }

        /// WebKit's record of a tab that sent a form holds what was sent: a password, or an order Back would send again.
        @Test(.timeLimit(minutes: 1), arguments: ["_self", "part"]) func aTabThatSentAFormIsntKept(into frame: String)
            async throws
        {
            let (server, address) = try await serving { request in
                request.hasPrefix("POST")
                    ? http("<title>Wrong password</title><script>top.sent = 1</script>")
                    : http(
                        """
                        <title>\(request.contains("GET /next") ? "Next" : "Sign In")</title><iframe name=part></iframe>
                        <form method=post action=/in target=\(frame)><input name=p value=hunter2></form>
                        """)
            }
            let rig = try AskRig(), place = rig.place, tab = rig.tab, id = try #require(place.tabs.front)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                for page in ["/", "/in", "/next"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Sign In" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("document.forms[0].submit(); 0")
            #expect(try await waitFor { try await rig.read("String(window.sent)") == "1" && !tab.web.isLoading })
            tab.load(address + "/next")
            #expect(try await waitFor { tab.page.title == "Next" && !tab.web.isLoading })
            tab.keepState()
            #expect(PageStates.of(rig.app).read(id)?.address != address + "/next")
            let woken = try #require(tab.waking()() as? BrowserTab)
            #expect(woken.asked.sentForm)   // nor once it slept
        }

        /// A tab of a space that locks isn't written down, and what was goes; so does that of one that is deleted.
        @Test(.timeLimit(minutes: 1), arguments: [true, false]) func aTabThatGoesOutOfSightIsForgotten(locks: Bool)
            async throws
        {
            let (server, address) = try await serving { _ in http("<title>One</title>") }
            let rig = try AskRig(), place = rig.place, states = PageStates.of(rig.app)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            place.all.add("Second")
            let space = place.all.current, id = place.tabs.open(address)
            #expect(try await waitFor { place.live[id]?.page.title == "One" && place.live[id]?.web.isLoading == false })
            place.live[id]?.keepState()
            #expect(states.read(id) != nil)
            if locks { place.setLock(of: space, to: true) } else { await place.delete(space: space) }
            #expect(states.read(id) == nil)
            place.live[id]?.keepState()
            #expect(states.read(id) == nil)
        }

        /// A record WebKit can't read leaves the tab at its address.
        @Test(.timeLimit(minutes: 1)) func aRecordThatCantBeReadOpensTheAddress() async throws {
            let (server, address) = try await serving { _ in http("<title>One</title>") }
            let rig = try AskRig(), url = try #require(URL(string: address))
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            rig.tab.wake(
                SleepingPage(
                    page: (url, "One"), state: Data("nothing".utf8), store: .default(), muteChoice: nil,
                    conditions: PageConditions(), usedSavedPassword: false))
            #expect(try await waitFor { rig.tab.web.title == "One" && !rig.tab.web.isLoading })   // not the record's
        }
    }
}
