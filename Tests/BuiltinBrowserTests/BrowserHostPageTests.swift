import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// A page an agent on a host drives is on the host's network: its loads go through the host's proxy, the host shows
/// before the address, and this Mac's own loopback is closed to it but for the ports forwarded from the host.
@MainActor @Test(.timeLimit(minutes: 1)) func aPageDrivenFromAHostReachesOnlyItsForwardedPorts() async throws {
    let app = AppModel(), address = "http://localhost:3002/"
    let legacy = BrowserTab(uri: TabURI.agentPage(address), app: app)
    #expect(legacy.web.url == nil && !legacy.web.isLoading)   // whose localhost it was isn't known
    let site = BrowserTab(uri: TabURI.agentPage("https://example.invalid/old"), app: app)   // an old page elsewhere loads
    #expect(try await waitFor { site.web.isLoading || site.web.url != nil || site.loadError != nil })
    #expect(
        BrowserTab.loopback("127.0.0.1:8080") && BrowserTab.loopback("app.localhost") && !BrowserTab.loopback("x.com"))
    let tab = BrowserTab(uri: TabURI.agentPage(address, session: "remote:\(UUID())"), app: app)
    let store = tab.web.configuration.websiteDataStore
    #expect(!store.isPersistent && tab.awaitsHostNetwork)
    tab.load(address)
    #expect(tab.web.url == nil && !tab.web.isLoading)
    await #expect(throws: RPCError.self) {
        try await tab.browse(.open, .object(["url": .string(address)]))
    }
    #expect(tab.awaitsHostNetwork && store.proxyConfigurations.isEmpty)
    try await tab.onHost(.object(["host": "box", "proxy": .int(1), "ports": .array([.int(3001)])]))
    #expect(!tab.hostChip.isHidden && tab.hostChip.title == "box")
    #expect(store.proxyConfigurations.count == 1)
    func failure(_ url: String) async throws -> String {
        tab.loadError = nil
        tab.load(url)
        _ = try await waitFor { tab.loadError != nil }
        return tab.loadError ?? ""
    }
    for closed in ["http://localhost:3002/", "http://127.0.0.1:8888/", "http://app.localhost:3001/"] {
        #expect(try await failure(closed).contains("content blocker"), "\(closed)")
    }
    // A call would go round the proxy, straight from this Mac. An agent's page here can still make one.
    let here = BrowserTab(uri: TabURI.agentPage("about:blank", session: "here"), app: app)
    for (page, calls) in [(tab, "undefined"), (here, "function")] {
        page.web.loadHTMLString("<title>Call</title>", baseURL: URL(string: "https://talk.example"))
        #expect(try await waitFor { page.web.title == "Call" && !page.web.isLoading })
        #expect(try await page.web.evaluateJavaScript("typeof RTCPeerConnection") as? String == calls)
    }
    // Nothing listens on the forwarded port in the test, so the load reaches the port and finds nobody.
    #expect(try await !failure("http://localhost:3001/").contains("content blocker"))
}

/// A file: address is the Mac's, which a program on the host must not read: such a page loads none, asked for by its
/// address or as the window a page opens. A page of an agent on this Mac still does.
@MainActor @Test(.timeLimit(minutes: 1), arguments: [true, false])
func aPageDrivenFromAHostLoadsNoFile(fromHost: Bool) async throws {
    let file = tmp().appendingPathComponent("a.html")
    try Data("<title>secret</title>".utf8).write(to: file)
    let owner = (fromHost ? AgentPages.remotePrefix : "") + UUID().uuidString
    let tab = BrowserTab(uri: TabURI.agentPage("about:blank", session: owner), app: AppModel())
    if fromHost { try await tab.onHost(.object(["host": "box", "proxy": .int(1), "ports": .array([])])) }
    let blocked = { (tab.drive?.logs ?? []).count { $0.contains("[blocked] file://") } }
    let loads: [@MainActor () -> Void] = [
        { tab.load(file.absoluteString) },
        {
            _ = tab.webView(
                tab.web, createWebViewWith: WKWebViewConfiguration(), for: Asked(file), windowFeatures: .init())
        }
    ]
    for (index, load) in loads.enumerated() {
        load()
        #expect(try await waitFor { fromHost ? blocked() == index + 1 : tab.web.title == "secret" })
        #expect(tab.web.url?.isFileURL == (fromHost ? nil : true))
    }
}

/// A page asking for a window at `url`.
private final class Asked: WKNavigationAction {
    private let asked: URLRequest
    init(_ url: URL) { asked = URLRequest(url: url) }
    override var request: URLRequest { asked }
}
