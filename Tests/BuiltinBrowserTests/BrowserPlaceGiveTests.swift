import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A tab of the browser's own that an agent gets to use, as it gets a page beside it in a project.

extension OneAtATime {
    /// The agent drives the tab wherever the user is meanwhile, the tab says so in the side, and Take Back ends it.
    @Test(.timeLimit(minutes: 1)) func anAgentUsesATabOfTheBrowsers() async throws {
        let rig = GiveRig(), app = rig.app
        defer {
            rig.done()
            rig.main.window?.orderOut(nil)
        }
        // The chat's own screen was never shown, so none of its tabs are loaded.
        app.worktrees.append(Worktree(id: "w2", repoId: "p", branch: "side", path: "/tmp/side"))
        app.sessions[0].worktreeId = "w2"
        let place = try app.workbench.openBrowser()
        place.restore()
        let tab = try #require(place.frontPage), id = try #require(place.tabs.front)
        try await rig.show("<button>Pay</button>", at: "https://shop.example/checkout", in: tab)
        func label() -> String { place.side.row(id)?.accessibilityLabel() ?? "" }
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot, in: "w2") }   // nothing given yet

        tab.hand(to: "c1")
        #expect(tab.agentLabel.stringValue == "Claude Code has this page")
        #expect(tab.plate?.hold?.words == "Claude Code has this page" && tab.agentSlotHeight.constant == 0)
        #expect(try await rig.run(.snapshot, in: "w2").string?.contains("Pay") == true)
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot, as: "c2") }
        #expect(try await waitFor { label().contains("Claude Code has this page") })

        #expect(place.side.row(id)?.agent.isHidden == false)

        place.open("http://127.0.0.1:9/")   // the user goes on to another tab, and to the projects
        let other = try #require(place.tabs.front)
        #expect(try await waitFor { place.side.row(other)?.agent.isHidden == true })
        app.workbench.see(.chats)
        #expect(try await rig.run(.eval, in: "w2", ["js": "document.querySelector('button').textContent"]) == "Pay")
        // What it does there now stands in the address's plate, under the light of a working name.
        #expect(try await waitFor { tab.plate?.hold?.words == "Claude Code runs a script" })
        #expect(tab.plate?.hold?.acts == true)
        rig.pages.show(tab.pageId)   // the page's mark on the agent's row
        #expect(app.workbench.inPlace && place.tabs.front == id)

        place.ask()   // ⌘J, on a page an agent has
        #expect(place.asking != nil)
        place.asking?.close()

        tab.toggleTakeOver()   // Take Back
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot, in: "w2") }
        #expect(try await waitFor { !label().contains("has this page") })

        tab.hand(to: "c1")
        app.sessions[0].status = .exited
        #expect(try await waitFor { tab.giving.grant == nil })   // nobody is left to have it
    }
}

extension AppOfItsOwn {
    /// What is asked about a page reaches the chat, which then stands beside it: with the page's text, or with the page
    /// itself when the user lets the agent use it.
    @Test(.timeLimit(minutes: 1), arguments: [false, true])
    func aQuestionReachesTheChat(uses: Bool) async throws {
        let rig = try await AppRig(), app = rig.app
        defer { rig.done() }
        app.extensions.reload()
        let heard = rig.root.appendingPathComponent("heard.txt").path
        let chat = try await rig.client.call(
            SessionCreate(worktreeId: rig.workspace.id, command: "stty -echo; exec cat > \(heard)"))
        app.upsert(chat)
        let main = MainWindowController(app: app)
        defer { main.window?.orderOut(nil) }
        app.workbench.show(workspace: rig.workspace.id)
        let place = try app.workbench.openBrowser()
        place.restore()
        let tab = try #require(place.frontPage)
        tab.web.loadHTMLString("<p>Baker Beach</p>", baseURL: URL(string: "https://tide.example/beaches"))
        #expect(try await waitFor { tab.page.url?.host == "tide.example" && !tab.web.isLoading })

        await place.send("When is low tide?", page: tab, to: .chat(chat.id, title: "Tides"), uses: uses)
        #expect(place.chat == chat.id)
        #expect(tab.giving.grant?.session == (uses ? chat.id : nil))
        func text() -> String { (try? String(contentsOfFile: heard, encoding: .utf8)) ?? "" }
        #expect(try await waitFor { text().contains("When is low tide?") })
        #expect(text().contains("On my page tide.example/beaches (kelp browser): When is low tide?") == uses)
        #expect(try await waitFor { text().contains("Baker Beach") == !uses })

        await place.send("And high tide?", page: tab, to: .chat(chat.id, title: "Tides"), uses: false)
        #expect(tab.giving.grant == nil)   // the switch says who has the page, so off takes it back
    }
}
