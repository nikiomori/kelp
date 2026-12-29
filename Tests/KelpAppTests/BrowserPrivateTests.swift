import AppKit
import Core
import TestSupport
import Testing
import WebKit
import os

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

/// The private space is one, never written down, and gone with its last tab.
@Test func thePrivateSpaceIsNeverKept() throws {
    var all = PlaceSpaces()
    let home = all.current, one = all.tabs.open("https://a.example/")
    all.add("Work")
    let work = all.current
    all.openPrivate()
    let hidden = all.current
    #expect(all.isPrivate && all.tabs.pages.map(\.address) == [PlaceTabs.blank])
    all.openPrivate()
    #expect(all.current == hidden && all.tabs.pages.count == 1)   // the empty tab there will do
    all.tabs.pages[0].address = "https://secret.example/"
    all.openPrivate()
    #expect(all.spaces.count == 3 && all.tabs.pages.count == 2)
    let empty = all.tabs.front
    all.tabs.front = all.tabs.pages.first { $0.id != empty }?.id
    all.openPrivate()
    #expect(all.tabs.pages.count == 2 && all.tabs.front == empty)
    all.tabs.close(all.tabs.pages[1].id)

    #expect(all.kept.spaces.map(\.id) == [home, work] && all.kept.current == work)
    #expect(try !String(decoding: JSONEncoder().encode(all.kept), as: UTF8.self).contains("secret"))
    all.send(all.tabs.pages[0].id, to: home)   // its page has the private cookies
    all.send(one, to: hidden)
    #expect(all.spaces.map(\.tabs.pages.count) == [1, 0, 1])
    all.current = home
    #expect(all.kept.current == home && all.kept.kept == all.kept)
}

extension OneAtATime {
    /// Of what a private page does nothing is saved, by Kelp's own settings and state as a whole: a usual page's visit
    /// is found there, a private one's isn't.
    @Test(.timeLimit(minutes: 1)) func aPrivatePageLeavesNoTrace() async throws {
        let rig = GiveRig(), app = rig.app
        let kept = (BrowserHistory.urls, BrowserHistory.titles, PageZoom.kept)
        defer {
            UserDefaults.standard.set(kept.0, forKey: BrowserHistory.key)
            UserDefaults.standard.set(kept.1, forKey: BrowserHistory.titlesKey)
            PageZoom.kept = kept.2
            rig.done()
            rig.main.window?.orderOut(nil)
        }
        let asked = OSAllocatedUnfairLock<[String]>(initialState: [])
        SiteIcons.of(app).fetch = { url in
            asked.withLock { $0.append(url.host ?? "") }
            return nil
        }
        let place = try app.workbench.openBrowser()
        place.restore()
        func visit(_ host: String, in tab: BrowserTab) async throws {
            tab.web.loadHTMLString("<title>At \(host)</title><p>Hello</p>", baseURL: URL(string: "https://\(host)/a"))
            #expect(try await waitFor { tab.page.title == "At \(host)" && !tab.web.isLoading })
            tab.zoom(1)
            #expect(tab.web.pageZoom > 1)
        }
        func saved(_ host: String) -> [Bool] {
            let state = "\(app.uiState.all(prefix: ""))", own = "\(UserDefaults.standard.dictionaryRepresentation())"
            return [state.contains(host), own.contains(host), asked.withLock { $0.contains(host) }]
        }

        try await visit("seen.example", in: try #require(place.frontPage))
        #expect(try await waitFor { saved("seen.example") == [true, true, true] })

        place.run("workspace.newGroup")   // ⇧⌘N, in the browser
        let tab = try #require(place.frontPage), first = try #require(place.privateStore)
        #expect(tab.isPrivate && !first.isPersistent && tab.web.configuration.websiteDataStore === first)
        #expect(!tab.placeBar.seal.isHidden && !tab.isPersonal)   // no password is saved or filled there
        try await visit("hidden.example", in: tab)
        place.open("https://hidden.example/behind", from: tab, inFront: false)
        place.look(at: "https://hidden.example/look")
        #expect(place.glance?.page.isPrivate == true && place.live.values.filter(\.isPrivate).count == 2)
        place.closeGlance()
        #expect(place.commandRows("hidden").contains { if case .tab = $0 { true } else { false } })

        place.all.current = try #require(place.all.spaces.first?.id)   // from elsewhere its tabs aren't found
        #expect(!place.commandRows("hidden").contains { if case .tab = $0 { true } else { false } })
        #expect(saved("hidden.example") == [false, false, false])
        #expect(BrowserPlace.kept(app)?.spaces.count == 1)

        place.all.openPrivate()
        place.all.remove(place.all.current)
        #expect(place.privateStore == nil && !place.live.values.contains(where: \.isPrivate) && !place.all.isPrivate)
        place.newPrivateTab()
        #expect(place.privateStore != nil && place.privateStore !== first)   // the logins are gone
        #expect(saved("hidden.example") == [false, false, false])
    }

    /// A page stays private asleep and awake, and so do the windows it opens, also behind the user's back. A link from
    /// another app never opens there, and closing the last tab ends it.
    @Test(.timeLimit(minutes: 1)) func whatComesFromAPrivatePageIsPrivate() async throws {
        let rig = GiveRig(), app = rig.app
        defer {
            rig.done()
            rig.main.window?.orderOut(nil)
        }
        let place = try app.workbench.openBrowser()
        place.restore()
        let home = place.all.current
        app.workbench.see(.chats)
        app.extensions.run("browser.newPrivate")   // from the projects
        #expect(app.workbench.inPlace)
        let hidden = place.all.current, tab = try #require(place.frontPage), id = try #require(place.tabs.front)
        try await rig.show("<p>One</p>", at: "https://hidden.example/one", in: tab)
        let store = tab.web.configuration.websiteDataStore

        place.all.current = home
        _ = try await tab.web.evaluateJavaScript("window.open('about:blank', 'mine'); 1")
        #expect(try await waitFor { place.all.spaces.last?.tabs.pages.count == 2 })
        #expect(place.all.current == home && place.tabs.pages.count == 1)

        place.sleep(tab)
        #expect(place.live[id] == nil)
        place.all.show(id)
        let woken = try #require(place.frontPage)
        #expect(woken !== tab && woken.isPrivate && woken.web.configuration.websiteDataStore === store)
        place.tabs.front = place.tabs.pages.last?.id
        #expect(place.frontPage?.isPrivate == true && place.frontPage !== woken)   // the window it opened

        place.open(fromApp: "https://mail.example/")
        #expect(place.all.current == home && place.frontPage?.isPrivate == false)
        place.all.current = hidden
        let menu = try #require(place.side.menu(for: id)).items.map(\.title)
        #expect(!menu.contains("Move to Space") && !menu.contains("Show Beside Agents"))
        #expect(place.side.menu(ofSpace: hidden)?.items.map(\.title) == ["Close Private Space"])
        for page in place.tabs.pages { place.tabs.close(page.id) }
        #expect(place.all.spaces.map(\.id) == [home] && place.privateStore == nil)
    }

    /// The browser's extensions neither run in a private page nor hear of it.
    @available(macOS 15.4, *)
    @Test(.timeLimit(minutes: 1)) func extensionsDontSeeAPrivatePage() throws {
        let rig = GiveRig(), app = rig.app
        defer {
            rig.done()
            rig.main.window?.orderOut(nil)
        }
        let place = try app.workbench.openBrowser()
        place.restore()
        let usual = try #require(place.frontPage), all = WebExtensions.of(app)
        #expect(usual.web.configuration.webExtensionController != nil)
        place.newPrivateTab()
        let tab = try #require(place.frontPage)
        #expect(tab.isPrivate && tab.web.configuration.webExtensionController == nil)
        #expect(all.window.pages.map(ObjectIdentifier.init) == [ObjectIdentifier(usual)])
    }
}

/// A site's icon that is a black mark on nothing stands on a light tile in a dark theme, and only there; one in colour
/// is left alone.
@MainActor @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func aBlackIconShowsOnADarkRow(
    theme: NSAppearance.Name
)
    throws
{
    func icon(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 4, dy: 4)).fill()
            return true
        }
    }
    let red = icon(.systemRed), black = IconTile.legible(icon(.black))
    #expect(IconTile.legible(red) === red)
    let map = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSAppearance(named: theme)?.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: map)
        black.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
        NSGraphicsContext.restoreGraphicsState()
    }
    let edge = try #require(map.colorAt(x: 8, y: 1)), middle = try #require(map.colorAt(x: 8, y: 8))
    #expect(middle.brightnessComponent < 0.1 && middle.alphaComponent > 0.9)
    #expect((edge.alphaComponent > 0.9) == (theme == .darkAqua))
}
