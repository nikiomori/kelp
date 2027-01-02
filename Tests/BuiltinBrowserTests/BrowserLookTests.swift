import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// How a site looks here: parts of it hidden by a click, its font, and always dark, with its own colours or its light ones
// turned over.

@MainActor private struct LookRig {
    let rig: AskRig, server: (server: NWListener, address: String)
    var tab: BrowserTab { rig.tab }
    var looks: SiteLooks { SiteLooks.of(rig.app) }

    /// The page is served, as only a site has a look that is kept.
    init(_ body: String, head: String = "") async throws {
        rig = try AskRig()
        SiteLooks.of(rig.app).kept = [:]   // kept across runs, as all of UserDefaults
        server = try await served(
            "<!doctype html><html><head>\(head)</head><body style='margin:0'>\(body)</body></html>")
        rig.window.setContentSize(NSSize(width: 1000, height: 700))
        try await open("/")
    }
    func open(_ path: String) async throws {
        rig.tab.load("http://\(server.address)\(path)")
        #expect(try await waitFor(40) { rig.tab.page.url?.path == path && !rig.tab.web.isLoading })
    }
    func end() {
        looks.kept = [:]
        server.server.cancel()
        rig.window.orderOut(nil)
    }
    /// How many notices about its parts there are, in whichever window has them: another test's may be first.
    var notices: Int {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return NSApp.windows.compactMap(\.contentView).flatMap(all).count { card in
            "\(type(of: card))" == "BannerCard"
                && all(card).contains { ($0 as? NSTextField)?.stringValue.contains(/^(Hidden|Click what)/) == true }
        }
    }
    func shows(_ id: String) async throws -> Bool {
        try await rig.tab.web.evaluateJavaScript("document.getElementById('\(id)').offsetHeight > 0") as? Bool == true
    }
    /// A move and a click of the pointer in the middle of an element, as Kelp's picker gets them.
    func click(_ id: String) async throws {
        _ = try await rig.tab.web.callAsyncJavaScript(
            """
            const r = document.getElementById(id).getBoundingClientRect();
            const at = {clientX: r.x + r.width / 2, clientY: r.y + r.height / 2, bubbles: true, cancelable: true};
            for (const type of ['mousemove', 'click'])
                document.elementFromPoint(at.clientX, at.clientY).dispatchEvent(new MouseEvent(type, at));
            """, arguments: ["id": id], contentWorld: BrowserTab.world)
    }
    /// How light the page is drawn at a point, 0…1. After other tests the browser's list may take 410 points of it.
    func light(_ x: CGFloat, _ y: CGFloat) async throws -> CGFloat {
        let image = try await rig.tab.web.takeSnapshot(configuration: nil)
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init))
        let scale = CGFloat(bitmap.pixelsWide) / image.size.width
        let colour = bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
        return try #require(colour).brightnessComponent
    }
}

extension OneAtATime {
    /// A part with a name of its own is gone from the whole site before the page is drawn, one without a name only
    /// from its page. Undo, and Show Hidden Parts, bring them back.
    @Test(.timeLimit(minutes: 2)) func aClickedPartIsHidden() async throws {
        let look = try await LookRig(
            """
            <div id="top" style="height:100px">Top</div>
            <div class="banner"><a id="ad" href="/bought" style="display:block;height:80px">Buy</a></div>
            <div style="height:60px"><p id="a12345" style="height:50px;margin:0">One</p></div>
            <div id="rest" style="height:60px"><p id="b12345" style="height:20px;margin:0">Two</p></div>
            """)
        defer { look.end() }
        let site = try #require(look.tab.ownHost)
        look.tab.pickParts()
        try await look.click("ad")
        #expect(try await waitFor { look.looks.kept[site]?.hidden == [.init(selector: "div.banner")] })
        #expect(try await waitFor { try await !look.shows("ad") })
        #expect(look.tab.page.url?.path == "/")   // the page got no click

        try await look.click("b12345")   // goes on until Esc
        let second = SiteLook.Part(selector: "#rest > p", page: "/")
        #expect(try await waitFor { look.looks.kept[site]?.hidden.last == second })
        #expect(try await waitFor { look.notices == 1 })   // each in the place of the one before
        try await look.open("/other")
        #expect(try await !look.shows("ad"))
        #expect(try await look.shows("b12345"))
        try await look.open("/")
        #expect(try await !look.shows("b12345"))

        let menu = look.tab.siteMenu()
        let all = try #require(menu.items.first { $0.title == "Show Hidden Parts" })
        #expect(NSApp.sendAction(try #require(all.action), to: all.target, from: all))
        #expect(try await waitFor { try await look.shows("b12345") })
        #expect(try await look.shows("ad"))
        #expect(look.looks.kept.isEmpty)
        #expect(!look.tab.siteMenu().items.contains { $0.title == "Show Hidden Parts" })
    }

    @Test(.timeLimit(minutes: 1)) func escEndsHiding() async throws {
        let look = try await LookRig("<div id='top' style='height:100px'>Top</div>")
        defer { look.end() }
        look.tab.pickParts()
        func picks() async throws -> Bool {
            try await look.tab.web.callAsyncJavaScript("return !!globalThis.kelpPick", contentWorld: BrowserTab.world)
                as? Bool == true
        }
        #expect(try await waitFor { try await picks() })
        _ = try await look.tab.web.evaluateJavaScript(
            "dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape'})); 0")
        #expect(try await waitFor { try await !picks() })
        try await look.click("top")
        #expect(look.looks.kept.isEmpty)
    }

    /// A site with light colours only is turned over, but for its pictures, and stays so on its next page.
    @Test(.timeLimit(minutes: 2)) func aLightSiteIsTurnedOver() async throws {
        let look = try await LookRig(
            """
            <img width="200" height="200" style="position:absolute;left:300px;top:0" src="data:image/svg+xml,
            <svg xmlns='http://www.w3.org/2000/svg' width='200' height='200'><rect width='200' height='200' fill='white'/></svg>">
            <div style="height:3000px">Words</div>
            <div style="position:fixed;left:0;top:0;width:100px;height:100px;background:#000"></div>
            """)
        defer { look.end() }
        let site = try #require(look.tab.ownHost)
        #expect(try await look.light(300, 300) > 0.95)
        await look.tab.toggleDark(site)
        #expect(look.looks.kept[site]?.dark == .turned)
        #expect(try await waitFor { try await look.light(300, 300) < 0.2 })
        #expect(try await waitFor { try await look.light(400, 100) > 0.8 })
        try await look.open("/next")
        #expect(try await look.light(300, 300) < 0.2)
        _ = try await look.tab.web.evaluateJavaScript("scrollTo(0, 1500)")
        #expect(try await waitFor { try await look.light(400, 100) < 0.2 })   // the picture is scrolled away
        #expect(try await look.light(50, 50) > 0.8)   // and what stays in place did
        await look.tab.toggleDark(site)
        #expect(try await waitFor { try await look.light(300, 300) > 0.95 })
        #expect(look.looks.kept.isEmpty && look.tab.web.appearance == nil)
    }

    /// The words get the font chosen, on every page of the site. Code and icons keep theirs.
    @Test(.timeLimit(minutes: 1)) func aSiteHasTheFontChosenForIt() async throws {
        let look = try await LookRig(
            """
            <p id="p">Words <b id="b">more</b></p><code id="code">let a</code><i class="nav-icon" id="icon">x</i>
            """, head: "<style>* { font-family: Papyrus }</style>")
        defer { look.end() }
        func fonts() async throws -> [String]? {
            try await look.tab.web.evaluateJavaScript(
                "['p', 'b', 'code', 'icon'].map(id => getComputedStyle(document.getElementById(id)).fontFamily)")
                as? [String]
        }
        func choose(_ title: String) throws {
            let menu = try #require(look.tab.siteMenu().items.first { $0.title == "Font" }?.submenu)
            let item = try #require(menu.items.first { $0.title == title })
            #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        }
        let own = Array(repeating: "Papyrus", count: 4)
        #expect(try await fonts() == own)
        try choose("Serif")
        let serif = ["ui-serif", "ui-serif", "Papyrus", "Papyrus"]
        #expect(try await waitFor { try await fonts() == serif })
        let menu = look.tab.siteMenu().items.first { $0.title == "Font" }?.submenu
        #expect(menu?.items.filter { $0.state == .on }.map(\.title) == ["Serif"])
        try await look.open("/next")
        #expect(try await fonts() == serif)
        try choose("The Site’s Own")
        #expect(try await waitFor { try await fonts() == own })
        #expect(look.looks.kept.isEmpty)
    }

    /// A site with dark colours of its own is asked for those.
    @Test(.timeLimit(minutes: 1)) func aSiteWithDarkColoursShowsThem() async throws {
        let look = try await LookRig(
            "<p>Words</p>",
            head: """
                <style>:root { color-scheme: light dark } body { background: #fff }
                @media (prefers-color-scheme: dark) { body { background: oklch(0.3 0 0) } }</style>
                """)
        defer { look.end() }
        look.rig.window.appearance = NSAppearance(named: .aqua)
        let site = try #require(look.tab.ownHost)
        #expect(try await waitFor { try await look.light(300, 300) > 0.95 })
        await look.tab.toggleDark(site)
        #expect(look.looks.kept[site]?.dark == .own)
        #expect(try await waitFor { try await look.light(300, 300) < 0.4 })
    }
}
