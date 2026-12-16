import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import KelpKit
@testable import WorkbenchKit

// A page an agent drives shows on its tab that the agent is at work there, as the agent's own tab does.

/// While the agent acts on its page the page's tab is working (the light across its title); once the page is no
/// longer lit it is not. The tab says who has the page, for its outline.
@MainActor
@Test(
    arguments: [(PageHold.acting, AgentStatus.working), (.waiting, nil), (.asks, nil), (nil, nil)]
        as [(PageHold?, AgentStatus?)])
func aPageTabWorksWhileItsAgentActsThere(hold: PageHold?, shows: AgentStatus?) {
    _ = testHome
    let app = AppModel()
    app.upsert(
        Session(
            id: "cart", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Cart"))
    let area = EditorArea(app: app, workspaceId: "w")
    let tab = TabRef(uri: TabURI.agentPage("http://localhost:3000", session: "cart"))
    let item = TabStrip.Item(id: tab.id, title: "Shop", toolTip: nil)
    let look = area.drivenLook(item, tab) { _ in [tab.id: ("cart", hold, false)] }
    #expect(look.badge?.status == shows && look.hold == hold)
    #expect(look.run == nil)   // the old tint on the logo, which never showed
}

/// In a pane without focus a tab at work stays bright, as one with news does; the others fade.
@MainActor
@Test(
    arguments: [(AgentStatus.working, 1), (.idle, Metrics.tabDim), (nil, Metrics.tabDim)] as [(AgentStatus?, CGFloat)])
func aTabAtWorkStaysBrightInAFadedPane(status: AgentStatus?, alpha: CGFloat) throws {
    let strip = TabStrip()
    strip.set(
        [
            TabStrip.Item(id: "page", title: "Shop", toolTip: nil, badge: status.map { TabBadge(status: $0) }),
            TabStrip.Item(id: "readme", title: "README.md", toolTip: nil)
        ], selected: "readme")
    strip.dimmed = true
    let content = try #require(strip.buttons.first?.content)
    #expect(abs(content.alphaValue - alpha) < 0.001)
}
