import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// An agent's page that no pane shows runs as one on screen while the agent works in it: it draws frames, its CSS
/// transitions end, and it says it's visible. Once the agent has stopped, it rests as hidden pages do.
@MainActor @Test(.timeLimit(minutes: 1)) func anAgentsPageOutOfViewRunsWhileTheAgentWorks() async throws {
    let tab = BrowserTab(uri: TabURI.agentPage("about:blank"), app: AppModel())
    BrowserTab.navigationStarts = .zero   // no action here starts a navigation
    defer { BrowserTab.navigationStarts = .milliseconds(150) }
    tab.web.loadHTMLString("<p>hi</p>", baseURL: URL(string: "http://localhost/"))
    func eval(_ js: String) async throws -> JSONValue { try await tab.browse(.eval, .object(["js": .string(js)])) }
    let frames = """
        new Promise(r => { let n = 0; const f = () => { n++; requestAnimationFrame(f) }; requestAnimationFrame(f);
          setTimeout(() => r(n), 300) })
        """
    let transition = """
        new Promise(r => { const d = document.body.appendChild(document.createElement('div'));
          d.style.transition = 'opacity 50ms'; d.offsetWidth; d.ontransitionend = () => r(true);
          d.style.opacity = '0.5'; setTimeout(() => r(false), 1000) })
        """

    func visibility() async throws -> String? {
        try await tab.web.evaluateJavaScript("document.visibilityState") as? String
    }
    _ = try await tab.browse(.info, .object([:]))
    #expect(try await waitFor { try await visibility() == "visible" })   // WebKit tells the page a moment later
    #expect((try await eval(frames).int ?? 0) > 0)
    #expect(try await eval(transition) == .bool(true))
    #expect(try await eval("innerWidth + 'x' + innerHeight") == .string("1280x800"))

    tab.resting.flush()   // the agent has stopped
    #expect(tab.park == nil && tab.web.superview != nil && tab.web.window == nil)
    #expect(try await waitFor { try await visibility() == "hidden" })
}

/// A page held out of view goes back into its tab as the tab comes on screen, and stays there through the agent's next
/// action. While the agent works, a page in view runs on when another window covers it, and once it stops, it doesn't.
@MainActor @Test(.timeLimit(minutes: 1)) func anAgentsPageGoesBackIntoItsTabWhenShown() async throws {
    let tab = BrowserTab(uri: TabURI.agentPage("about:blank"), app: AppModel())
    BrowserTab.navigationStarts = .zero   // no action here starts a navigation
    defer { BrowserTab.navigationStarts = .milliseconds(150) }
    tab.web.loadHTMLString("<p>hi</p>", baseURL: URL(string: "http://localhost/"))
    _ = try await tab.browse(.info, .object([:]))
    let home = try #require(tab.park?.home)

    let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered,
        defer: true)   // never shown
    window.contentView?.pin(tab.view)
    #expect(tab.park == nil && tab.web.superview === home && tab.web.window === window)
    _ = try await tab.browse(.info, .object([:]))
    #expect(tab.park == nil && tab.web.window === window)
    func seesCover() -> Bool? { tab.web.value(forKey: "_windowOcclusionDetectionEnabled") as? Bool }
    #expect(seesCover() == false)
    tab.resting.flush()
    #expect(seesCover() == true && tab.web.window === window)
}
