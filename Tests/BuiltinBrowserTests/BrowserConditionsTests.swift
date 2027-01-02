import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// What a page is tested under: each condition on a real page, how far it reaches, and who may change what.

/// A tab on a local page of its own.
@MainActor private func openPage(_ uri: String = "about:blank", app: AppModel? = nil) async throws -> BrowserTab {
    _ = testHome
    let tab = BrowserTab(uri: uri, app: app ?? AppModel()), folder = FileManager.default.temporaryDirectory
    let file = folder.appendingPathComponent("kelp-conditions-\(UUID().uuidString).html")
    try "<title>Shop</title>".write(
        to: file, atomically: true, encoding: .utf8)
    tab.web.loadFileURL(file, allowingReadAccessTo: folder)
    #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
    return tab
}
@MainActor private func value(_ script: String, _ tab: BrowserTab) async throws -> String {
    "\(try await tab.run("return " + script, page: true) ?? "nil")"
}
/// A number its document keeps from the first time it's asked: another one after the page opened again. Not
/// `performance.timeOrigin`, which moves by some milliseconds now and then while the page's process is slowed.
private let opened = "(window.openedAs ??= Math.random()) + ''"
private let hasWebGL = "!!document.createElement('canvas').getContext('webgl') + ''"
private func words(_ pairs: [String: String], reset: Bool = false) -> JSONValue {
    .object(["set": .object(pairs.mapValues(JSONValue.string)), "reset": .bool(reset)])
}

/// Without graphics acceleration there is no WebGL, and the page opens again for it. Size, dark and a slower processor
/// take effect where it stands. Reset puts all of it back.
@MainActor @Test(.timeLimit(minutes: 1)) func anAgentTestsItsPageUnderConditions() async throws {
    let tab = try await openPage(TabURI.agentPage("about:blank"))
    #expect(try await value(hasWebGL, tab) == "true")
    let first = try await value(opened, tab)
    let here = try await tab.browse(.set, words(["size": "390x844", "appearance": "dark", "cpu": "2"]))
    #expect(here["conditions"] == "390×844, 2× slower, dark" && here["reopened"] == false)
    #expect(
        try await value("innerWidth + ' ' + matchMedia('(prefers-color-scheme: dark)').matches", tab)
            == "390 true")
    #expect(try await value(opened, tab) == first)
    #expect(tab.brake?.pid == tab.webProcess && tab.brake?.slower == 2)

    let again = try await tab.browse(.set, words(["gpu": "off"]))
    #expect(again["conditions"] == "390×844, 2× slower, no graphics acceleration, dark" && again["reopened"] == true)
    let second = try await value(opened, tab)
    #expect(try await value(hasWebGL, tab) == "false")
    #expect(second != first)
    #expect(try await tab.browse(.info, .object([:]))["conditions"] == again["conditions"])

    let back = try await tab.browse(.set, words([:], reset: true))
    #expect(back["reopened"] == true && tab.conditions == PageConditions() && tab.brake == nil)
    #expect(try await value(hasWebGL, tab) == "true")
    #expect(try await value(opened, tab) != second)
    // One wrong word, and none of them is set.
    await #expect(throws: RPCError.self) { try await tab.browse(.set, words(["cpu": "4", "gpu": "maybe"])) }
    #expect(tab.conditions == PageConditions())
}

/// Offline stops the page's requests, those to this Mac's own servers too, and the page hears it as from the system.
/// What failed to open meanwhile opens once the network is back.
@MainActor @Test(.timeLimit(minutes: 1)) func anOfflinePageReachesNothing() async throws {
    _ = testHome
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { _, _, _, _ in
            let reply =
                "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 19\r\nConnection: close\r\n\r\n<title>Shop</title>"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
    server.start(queue: .global())
    defer { server.cancel() }
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    let address = "http://localhost:\(try #require(server.port).rawValue)/"
    let tab = BrowserTab(uri: TabURI.agentPage("about:blank"), app: AppModel())
    tab.load(address)
    #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
    let asks = "await fetch('/', {cache: 'no-store'}).then(r => r.status + '', () => 'failed') + navigator.onLine"
    _ = try await value("(window.heard = '', onoffline = ononline = e => { heard += e.type }, 1)", tab)

    #expect(try await value(asks, tab) == "200true")
    #expect(try await tab.browse(.set, words(["network": "offline"]))["conditions"] == "offline")
    #expect(try await value(asks, tab) == "failedfalse")
    _ = try await tab.browse(.set, words(["network": "online"]))
    #expect(try await value(asks + " + heard", tab) == "200trueofflineonline")

    var next = PageConditions()
    next.offline = true
    tab.test(under: next)
    await tab.connect()
    tab.load(address + "cart")
    #expect(try await waitFor { tab.failed != nil && !tab.web.isLoading })
    tab.test(under: PageConditions())
    #expect(try await waitFor { tab.failed == nil && tab.page.title == "Shop" })
}

/// A condition reaches the tab it was set in, not another one. It stays with the tab through its page's sleep. A window
/// the page opens starts with the engine's switches as they are there, says so, and can be put back on its own.
@MainActor @Test(.timeLimit(minutes: 1)) func aConditionStaysInItsTab() async throws {
    let app = AppModel()
    let changed = try await openPage(app: app), other = try await openPage(app: app)
    var next = PageConditions()
    next.graphics = false
    next.slower = 4
    next.size = .init(390, 844)
    #expect(changed.test(under: next))
    #expect(try await waitFor { !changed.web.isLoading && changed.page.title == "Shop" })
    #expect(try await value(hasWebGL, changed) == "false")
    #expect(try await value(hasWebGL, other) == "true")
    #expect(other.conditions == PageConditions() && other.brake == nil)
    // Out of sight a page stands still by itself.
    #expect(changed.brake == nil)
    changed.onScreen = true
    changed.slowDown()
    #expect(changed.brake?.pid == changed.webProcess)

    changed.web.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
    let before = Set(BrowserTab.opened.keys)
    _ = try await value("!!window.open('about:blank') + ''", changed)
    let key = try #require(Set(BrowserTab.opened.keys).subtracting(before).first)
    let window = BrowserTab(uri: key, app: app)
    #expect(window.openedByPage && window.changed.words == ["no graphics acceleration"])
    #expect(try await value(hasWebGL, window) == "false")
    window.test(under: PageConditions())
    #expect(try await waitFor { try await value(hasWebGL, window) == "true" })
    #expect(try await value(hasWebGL, changed) == "false" && changed.conditions == next)

    let woken = try #require(changed.waking()() as? BrowserTab)
    #expect(woken.conditions == next && woken.viewport == CGSize(width: 390, height: 844))
    #expect(try await waitFor { woken.page.title == "Shop" && !woken.web.isLoading })
    #expect(try await value(hasWebGL, woken) == "false")
}

/// The line under the bar says what is changed, with Reset. Once an agent drives the page, its line says it instead.
@MainActor @Test func aChangedPageSaysSo() async throws {
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    #expect(tab.changed.words.isEmpty)
    var next = PageConditions()
    next.size = .init(390, 844)
    next.slower = 4
    next.offline = true
    next.graphics = false
    next.flags = ["CSSCornerShapeEnabled": true, "OffscreenCanvasEnabled": false]
    tab.test(under: next)
    #expect(
        tab.changed.words
            == ["Phone 390×844", "4× slower", "offline", "no graphics acceleration", "2 flags changed"])
    tab.watch()
    tab.showAgentBar()
    #expect(tab.changed.words.isEmpty)
    #expect(tab.agentLabel.stringValue.hasSuffix("is using this page") && tab.stripLook().hand)   // Take Over
    let detail = "Your click or key in the page takes it over"
    #expect(tab.agentDetail.stringValue == ([detail] + next.words).joined(separator: " · "))
    tab.test(under: PageConditions())
    #expect(tab.agentDetail.stringValue == detail)
}

/// The line goes away also when the change is taken back while the line still opens.
@MainActor @Test func aChangeTakenBackAtOnceLeavesNoLine() async throws {
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered,
        defer: true)
    window.contentView?.pin(tab.view)
    window.layoutIfNeeded()
    var next = PageConditions()
    next.size = .init(390, 844)
    tab.test(under: next)
    #expect(try await waitFor { tab.changed.frame.height > 20 })
    tab.test(under: PageConditions())
    #expect(try await waitFor { tab.changed.frame.height == 0 })
    tab.test(under: next)
    tab.test(under: PageConditions())
    // Opening takes `Motion.base`: the line is still away once that is long over.
    var away = 0
    #expect(
        try await waitFor {
            away = tab.changed.frame.height == 0 ? away + 1 : 0
            return away > 12
        })
}

/// A flag is found by a part of its name that only one has, and set as the engine's own switch. An agent changes them
/// on a page of its own, never on the user's.
@MainActor @Test(.timeLimit(minutes: 1)) func anAgentChangesFlagsOnItsOwnPageOnly() async throws {
    #expect(try WebFlags.find("corner-shape").id == "CSSCornerShapeEnabled")
    #expect(try WebFlags.find("OffscreenCanvas").id == "OffscreenCanvasEnabled")
    for typed in ["canvas", "no such flag", ""] {
        #expect(throws: BrowserWords.Wrong.self, "\(typed)") { try WebFlags.find(typed) }
    }
    let own = try await openPage(TabURI.agentPage("about:blank")), users = try await openPage()
    let shape = "CSS.supports('corner-shape', 'bevel') + ''"
    let usual = try WebFlags.find("corner-shape").usual, other = usual ? "off" : "on"   // on from macOS 27.3.1
    #expect(try await value(shape, own) == "\(usual)")
    let set = try await own.browse(.set, words(["flag.corner-shape": other]))
    #expect(set["conditions"] == .string("CSSCornerShapeEnabled \(other)") && set["reopened"] == true)
    #expect(try await value(shape, own) == "\(!usual)")
    _ = try await own.browse(.set, words(["flag.corner-shape": "default"]))
    #expect(own.conditions.flags.isEmpty)
    #expect(try await value(shape, own) == "\(usual)")

    await #expect(throws: RPCError.self) { try await users.browse(.set, words(["flag.corner-shape": other])) }
    #expect(users.conditions.flags.isEmpty)
}
