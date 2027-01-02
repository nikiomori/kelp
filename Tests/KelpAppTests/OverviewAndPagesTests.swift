import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// From Agents Overview to a page and back to it, by each way that goes from a project's chat and back.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct OverviewAndThePage {
        /// Agents Overview on screen, with the first chat of the project behind it used before, and a page of the
        /// user's own out of sight.
        @MainActor private struct Rig {
            let chats: ChatPagesRig, page: BrowserTab
            var bench: Workbench { chats.bench }
            var main: MainWindowController { chats.halves.main }
            var tab: AgentTab { main.agentTab }
            var edge: NSPoint { NSPoint(x: tab.solidInWindow.midX, y: tab.solidInWindow.midY) }
            var overview: NSView? { main.editors.page?.view }

            init() async throws {
                let chats = try ChatPagesRig(), page = try #require(chats.place.frontPage)
                (self.chats, self.page) = (chats, page)
                chats.bench.focus(session: "s1")
                #expect(try await waitFor { chats.bench.lastSession == "s1" })
                page.web.loadHTMLString("<title>Tides</title>words", baseURL: URL(string: "https://tides.example/"))
                #expect(try await waitFor(40) { page.page.title == "Tides" && !page.web.isLoading })
                chats.halves.see(.chats)
                chats.bench.show(page: TabURI.overview)
                let main = chats.halves.main
                #expect(try await waitFor { main.right.item.isCollapsed && !main.isSliding })
                chats.halves.lay()
                main.pageSwipe.sign.haptics = Taps()
                tab.sign.haptics = Taps()
            }
            /// Two fingers to the left. Whether each move was kept from what is under them.
            @discardableResult func swipe(at place: NSPoint? = nil) throws -> [Bool] {
                let view = try #require(overview), at = place ?? view.convert(view.bounds, to: nil).spot
                return try [(.began, -20), (.changed, -400), (.ended, 0)].map {
                    main.pageSwipe.holds(try wheel($0, $1), at: at)
                }
            }
            func toThePage() async throws {
                chats.halves.see(.web)
                let tab = tab
                #expect(try await waitFor { !tab.isHidden && tab.screen == TabURI.overview })
                page.pull.arrive(at: ProcessInfo.processInfo.systemUptime - Motion.hold - 0.01)
            }
        }

        @Test(arguments: ["key", "fingers"]) func aPageComes(how: String) async throws {
            let rig = try await Rig()
            defer { rig.chats.end() }
            if how == "key" {
                rig.chats.halves.app.extensions.run("browser.switch")
            } else {
                #expect(try rig.swipe() == [true, true, true])
            }
            #expect(rig.bench.sight == .web && rig.bench.placeInFront && rig.chats.beside == rig.chats.own)
        }

        /// Each way back leads to Agents Overview with the keys in it, not to the chat of the project behind it.
        @Test(arguments: ["key", "fingers", "Back", "click"]) func overviewIsBack(how: String) async throws {
            let rig = try await Rig(), overview = try #require(rig.overview)
            defer { rig.chats.end() }
            try await rig.toThePage()
            switch how {
            case "key": rig.chats.halves.app.extensions.run("browser.switch")
            case "fingers":
                for (phase, dx) in [(.began, 20), (.changed, 400), (.ended, 0)] as [(NSEvent.Phase, Int32)] {
                    rig.page.webView(rig.page.web, didNotHandleWheelEvent: try wheel(phase, dx))
                }
            case "Back":
                #expect(rig.page.back.isEnabled)
                rig.page.goBack()
            default: rig.chats.halves.hand.click(rig.edge)
            }
            #expect(rig.bench.sight == .chats && rig.bench.page == TabURI.overview && rig.overview === overview)
            #expect(try await waitFor { rig.tab.isHidden && !rig.main.webHoldsKeys })
            #expect((rig.main.window?.firstResponder as? NSView)?.isDescendant(of: overview) == true)
        }

        /// With ⌥ it comes beside the page.
        @Test func overviewComesBesideThePage() async throws {
            let rig = try await Rig()
            defer { rig.chats.end() }
            try await rig.toThePage()
            rig.chats.halves.hand.click(rig.edge, .option)
            #expect(rig.bench.sight == .both && rig.bench.page == TabURI.overview)
        }

        /// The tab at the page's edge says how the chat Overview talks through is, takes nothing for it, and leads to
        /// Overview while it asks. Once a project is on screen again, it is that one's chat.
        @Test func theTabAtTheEdgeIsOverviews() async throws {
            let rig = try await Rig(), app = rig.chats.halves.app, tab = rig.tab
            defer { rig.chats.end() }
            try await rig.toThePage()
            #expect(tab.agent == nil && rig.bench.agentAtEdge == nil)
            #expect(tab.accessibilityLabel() == String(localized: "Back to \(String(localized: "Agents Overview"))"))
            var manager = Session(id: "m", worktreeId: nil, cwd: "/tmp", command: "claude", agent: "claude")
            (manager.role, manager.status) = (.overview, .waiting)
            app.sessions.append(manager)
            #expect(try await waitFor { tab.agent?.id == "m" })
            #expect(AgentsPill.Said(app, done: false)?.next.id != "m")   // it isn't counted twice
            rig.bench.takeDrop = { _, _, _ in true }
            #expect(tab.draggingTaker(FileDrag(at: rig.edge, .string, "low water")) == [])
            rig.bench.answerHere = { _, _ in true }
            rig.chats.halves.hand.click(rig.edge)
            #expect(rig.bench.sight == .chats && rig.bench.page == TabURI.overview)

            rig.bench.focus(session: "s1")
            rig.chats.halves.see(.web)
            #expect(try await waitFor { tab.screen == nil && tab.agent?.id == "s1" })
        }

        /// The clock of a chat at its limit goes with that chat: Overview, with no chat of its own yet, has no mark.
        @Test func anotherChatsMarkIsntOverviews() async throws {
            let rig = try await Rig(), app = rig.chats.halves.app, tab = rig.tab
            defer { rig.chats.end() }
            let mark = try #require(tab.subviews.compactMap { $0 as? StatusMark }.first)
            app.sessions[0].limitHit = LimitHit(kind: "5-hour", resets: "3pm")
            rig.bench.focus(session: "s1")
            rig.chats.halves.see(.web)
            #expect(try await waitFor { tab.agent?.id == "s1" && mark.limited })
            rig.bench.show(page: TabURI.overview)
            try await rig.toThePage()
            #expect(tab.agent == nil && !mark.limited && mark.status == .idle)
        }

        /// What scrolls sideways in Overview keeps its scroll, and the list beside it has no such swipe.
        @Test func otherMovesAreOverviews() async throws {
            let rig = try await Rig(), overview = try #require(rig.overview)
            defer { rig.chats.end() }
            let list = rig.main.sidebar.view
            #expect(try rig.swipe(at: list.convert(list.bounds, to: nil).spot) == [false, false, false])
            let wide = NSScrollView(frame: NSRect(x: 40, y: 40, width: 200, height: 80))
            wide.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 80))
            overview.addSubview(wide)
            #expect(try rig.swipe(at: wide.convert(wide.bounds, to: nil).spot) == [false, false, false])
            #expect(rig.bench.sight == .chats)
        }
    }
}

extension AgentTab {
    /// What it answers a drag over it.
    fileprivate func draggingTaker(_ drag: FileDrag) -> NSDragOperation {
        subviews.first { !$0.registeredDraggedTypes.isEmpty }?.draggingEntered(drag) ?? []
    }
}

/// A symbol on the sign has its name's colour once the sign is lit, or it would be the ground's.
@MainActor @Test func aSymbolShowsOnALitSign() throws {
    let sign = PullSign(.left), icon = try #require(sign.subviews.compactMap { $0 as? NSImageView }.first)
    sign.show(.symbol("rectangle.3.group"), "Agents Overview")
    sign.pull(by: 100)
    #expect(icon.contentTintColor == .labelColor)
    sign.pull(by: 400)
    #expect(icon.contentTintColor == .cardGround)
}
