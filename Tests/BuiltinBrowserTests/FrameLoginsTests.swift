import AppKit
import SwiftUI
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@testable import Core
@testable import CorePasswords
@_spi(Window) @testable import KelpKit

private typealias Login = BrowserPasswords.Login

/// A page of the user's at shop.example.test with the sign-in of `LoginSite` in a frame. Its clicks are a mouse's, in a
/// window, because only a person's count, and they alone say where a frame is.
@MainActor private final class FramedPage: NSObject, WKScriptMessageHandler {
    static let shop = "https://shop.example.test"
    let tab = BrowserTab(uri: "about:blank", app: AppModel()), site: LoginSite, passwords = BrowserPasswords(store: nil)
    /// The frame's document, as WebKit names it.
    private(set) var frame: WKFrameInfo?
    private let world = WKContentWorld.world(name: "test")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true)

    init(_ site: LoginSite) {
        self.site = site
        super.init()
        let content = tab.web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: world, name: "frames")
        content.addUserScript(
            WKUserScript(
                source: "addEventListener('load', () => webkit.messageHandlers.frames.postMessage(1))",
                injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        window.isReleasedWhenClosed = false
        window.contentView = tab.view
        window.orderFront(nil)
        tab.view.layoutSubtreeIfNeeded()
    }
    isolated deinit { window.close() }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if !message.frameInfo.isMainFrame { frame = message.frameInfo }
    }

    /// Opens a page around the frame, some way down and right in it.
    func load(_ tag: String = "", at page: String = shop) async throws {
        frame = nil
        let url = try #require(URL(string: page + "/checkout"))
        tab.web.loadHTMLString(
            "<h1>Pay</h1><iframe \(tag) src='\(site.origin)/bare' style='margin: 40px; width: 500px; height: 300px'>"
                + "</iframe>", baseURL: url)
        try #require(try await waitFor { frame != nil && !tab.web.isLoading })
    }
    @discardableResult func js(_ script: String, in frame: WKFrameInfo? = nil) async throws -> Any? {
        try await tab.web.callAsyncJavaScript(script, arguments: [:], in: frame, contentWorld: .page)
    }
    func value(_ id: String) async throws -> String? {
        try await js("return document.getElementById('\(id)').value", in: frame) as? String
    }
    /// Where a field of the frame's is in the web view, reckoned from the page's side.
    func place(_ id: String) async throws -> NSRect {
        let box = "const b = %.getBoundingClientRect(); return [b.x, b.y, b.width, b.height]"
        let outer = try #require(
            try await js(box.replacingOccurrences(of: "%", with: "document.querySelector('iframe')")) as? [Double])
        let inner = try #require(
            try await js(box.replacingOccurrences(of: "%", with: "document.getElementById('\(id)')"), in: frame)
                as? [Double])
        let border = 2.0, zoom = tab.web.pageZoom
        return NSRect(
            x: (outer[0] + border + inner[0]) * zoom, y: (outer[1] + border + inner[1]) * zoom, width: inner[2] * zoom,
            height: inner[3] * zoom)
    }
    func click(_ id: String) async throws {
        let box = try await place(id), point = tab.web.convert(NSPoint(x: box.midX, y: box.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { tab.web.mouseDown(with: event) } else { tab.web.mouseUp(with: event) }
        }
        // The click went through the page, and what Kelp heard of it came before this answer.
        try await js("return 1", in: frame)
        try await js("return 1")
    }
    /// Types a login in the frame's form and presses its button.
    func signIn(_ name: String, _ password: String) async throws {
        try await js("user.value = '\(name)'; pw.value = '\(password)'", in: frame)
        try await click("go")
    }
    func offered() async throws -> LoginList {
        try #require(try await waitFor { tab.logins.list != nil })
        return try #require(tab.logins.list)
    }
    func login(_ name: String, at origin: String? = nil) throws -> Login {
        try #require(Login(site: origin ?? site.origin, username: name))
    }
    var card: SavePasswordCard? {
        tab.logins.card?.allSubviews(of: NSHostingView<SavePasswordCard>.self).first?.rootView
    }
    var siteName: String { String(site.origin.dropFirst("https://".count)) }
}

@MainActor private func withFrame(_ body: (FramedPage) async throws -> Void) async throws {
    _ = TestIsolation.root
    _ = NSApplication.shared
    let site = try await LoginSite()
    defer { site.stop() }
    _ = trustsLocalhost
    PageLogins.patience = .milliseconds(300)
    defer { PageLogins.patience = .seconds(3) }
    let page = FramedPage(site)
    let forget: () async throws -> Void = {
        for origin in [site.origin, FramedPage.shop] {
            for login in try await page.passwords.logins(for: origin) { try await page.passwords.remove(login) }
        }
    }
    do { try await body(page) } catch {
        try await forget()
        throw error
    }
    page.tab.logins.closeList()
    try await forget()
}

private let adas = "pa+ss wörd&1"

extension OneAtATime {
    /// The frame's site's accounts come under its field, with that site named, and the password reaches it alone,
    /// on a page zoomed in too.
    @Test(.timeLimit(minutes: 1)) func aFrameIsOfferedItsOwnSitesAccounts() async throws {
        try await withFrame { page in
            page.tab.web.pageZoom = 1.5
            try await page.passwords.save(adas, for: page.login("ada"))
            try await page.passwords.save("shops", for: page.login("sam", at: FramedPage.shop))
            try await page.load()
            try await page.click("user")
            let list = try await page.offered()
            #expect(list.choices.frame == .init(site: page.siteName, page: "shop.example.test"))
            #expect(list.choices.rows.count == 2)
            if case .account(let first) = list.choices.rows[0] { #expect(first.login == (try page.login("ada"))) }
            let field = try await page.place("user"),
                window = try #require(list.card?.contentViewController?.view.window)
            let under = page.window.convertToScreen(page.tab.web.convert(field, to: nil))
            #expect(abs(window.frame.maxY - under.minY) < 20 && abs(window.frame.minX - under.minX) < 20)
            #expect(try await page.value("pw") == "")   // nothing goes in until a pick
            #expect(list.take(36))   // Return
            try #require(try await waitFor { try await page.value("pw") == adas })
            #expect(try await page.value("user") == "ada")
            try await page.click("go")
            try #require(try await waitFor { page.site.seen.contains("GET /home") })
            #expect(page.card == nil)   // it is saved already
        }
    }

    /// Saved for the frame's site once that took it, also when the page takes the frame away, and not when it asks
    /// again.
    @Test(.timeLimit(minutes: 1), arguments: ["goes on", "is taken away", "asks again"])
    func aPasswordSentInAFrameIsOfferedForItsSite(_ frame: String) async throws {
        try await withFrame { page in
            try await page.load()
            if frame == "is taken away" {
                try await page.js("document.forms[0].onsubmit = e => e.preventDefault()", in: page.frame)
            }
            try await page.signIn("ada", frame == "asks again" ? "wrong" : adas)
            if frame == "asks again" {
                try #require(try await waitFor { page.site.seen.contains("POST /session") })
                try #require(try await waitFor { page.tab.logins.sent == nil && !page.tab.logins.holds })
                #expect(page.card == nil)
                return
            }
            if frame == "is taken away" {
                try #require(try await waitFor { page.tab.logins.sent != nil })
                try await page.js("document.querySelector('iframe').remove()")
            }
            try #require(try await waitFor { page.card != nil })
            let card = try #require(page.card)
            #expect(try card.login == page.login("ada") && card.site == page.siteName && card.isNew)
            card.answer(.save)
            try #require(
                try await waitFor { try await page.passwords.logins(for: page.site.origin).contains(page.login("ada")) }
            )
            #expect(try await page.passwords.password(for: page.login("ada")) == adas)
            #expect(try await page.passwords.logins(for: FramedPage.shop).isEmpty)
        }
    }

    /// A slow page in the frame has come once its document began: what it asks shows only when it loaded.
    @Test(.timeLimit(minutes: 1)) func aSlowFrameIsWaitedFor() async throws {
        try await withFrame { page in
            try await page.load()
            let logins = page.tab.logins, frame = try #require(page.frame)
            let says = { (said: [String: Any]) in logins.heard(said, from: page.site.origin, in: frame) }
            says(["sent": true, "name": "ada", "password": "wrong"])
            says(["left": true])
            says(["came": true])
            try await page.js("await new Promise(r => setTimeout(r, 900))")   // three times what it may take
            #expect(logins.sent != nil && page.card == nil)
            says(["came": true, "asks": true])
            #expect(logins.sent == nil && page.card == nil)
        }
    }

    /// With a page around it that isn't secure, or shut off by the page from its own site, a frame gets nothing, and
    /// nothing sent in it is kept.
    @Test(.timeLimit(minutes: 1), arguments: ["http://shop.example.test", "sandbox"])
    func aFrameThatIsNotSafeGetsNoPasswords(_ why: String) async throws {
        try await withFrame { page in
            try await page.passwords.save(adas, for: page.login("ada"))
            if why == "sandbox" {
                try await page.load("sandbox='allow-forms allow-scripts'")
            } else {
                try await page.load(at: why)
            }
            let asked = page.tab.logins.asked
            try await page.click("user")
            #expect(page.tab.logins.asked == asked && page.tab.logins.list == nil)
            try await page.signIn("ben", "two")
            try #require(try await waitFor { page.site.seen.contains("POST /session") })
            #expect(page.tab.logins.sent == nil && page.card == nil)
        }
    }

    /// The site is checked again in the document that gets the password: a frame can go elsewhere with the list open.
    @Test(.timeLimit(minutes: 1)) func aFrameThatWentToAnotherSiteIsNotFilled() async throws {
        try await withFrame { page in
            try await page.load()
            let login = try page.login("ada"), frame = try #require(page.frame),
                store = page.tab.passwordFillTarget?.store
            let target = { (origin: String, around: String) in
                BrowserTab.PasswordFillTarget(origin: origin, store: store, frame: frame, page: around)
            }
            // The whole page may have gone, whatever the frame shows.
            let gone = target(page.site.origin, "https://other.example.test")
            #expect(try await !page.tab.fillPassword(adas, for: login, at: gone))
            #expect(try await page.value("pw") == "")
            let other = try await LoginSite()
            defer { other.stop() }
            try await page.js("document.querySelector('iframe').src = '\(other.origin)/bare'")
            try #require(try await waitFor { page.frame?.securityOrigin.port != frame.securityOrigin.port })
            let filled = try? await page.tab.fillPassword(
                adas, for: login, at: target(page.site.origin, FramedPage.shop))
            #expect(filled != true)
            #expect(try await page.value("pw") == "")
        }
    }

    /// A frame of the page's own site has nothing to explain, and neither list nor card outlives it.
    @Test(.timeLimit(minutes: 1)) func aFrameOfThePagesOwnSiteLooksAsThePageDoes() async throws {
        try await withFrame { page in
            try await page.passwords.save(adas, for: page.login("ada"))
            page.tab.web.load(URLRequest(url: try #require(URL(string: page.site.origin + "/around"))))
            try #require(try await waitFor { page.frame != nil && !page.tab.web.isLoading })
            try await page.click("pw")
            #expect(try await page.offered().choices.frame == nil)
            try await page.js("document.querySelector('iframe').remove()")
            try #require(try await waitFor { page.tab.logins.list == nil })
        }
    }
}
