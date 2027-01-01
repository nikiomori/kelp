import AppKit
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser

extension OneAtATime {
    /// The user's tabs, private ones and agents' pages all run in one of WebKit's pools: each more is a wait for macOS on
    /// the main thread.
    @MainActor @Test func allPagesShareOnePool() throws {
        let rig = try AskRig()
        defer { rig.window.orderOut(nil) }
        func pool(_ tab: BrowserTab?) throws -> ObjectIdentifier {   // a tab itself takes minutes to print, if it fails
            ObjectIdentifier(try #require(tab?.web.configuration.value(forKey: "processPool") as? NSObject))
        }
        let mine = try pool(rig.tab)
        rig.place.newPrivateTab()
        let secret = try pool(rig.place.frontPage)
        #expect(secret == mine)
        let agents = try pool(BrowserTab(uri: TabURI.agentPage("about:blank", session: "s1"), app: rig.app))
        #expect(agents == mine)
        let beside = try pool(BrowserTab(uri: "about:blank", app: rig.app))   // beside the agents
        #expect(beside == mine)
    }
}
