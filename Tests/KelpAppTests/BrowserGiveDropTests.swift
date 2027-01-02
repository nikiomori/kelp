import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

@MainActor
extension GiveRig {
    /// The pane that shows the tab of `chat`, beside the page's, and that tab.
    fileprivate func pane(of chat: String) throws -> (view: GroupView, area: EditorArea, tab: TabRef) {
        let area = try #require(app.workbench.editor)
        let tab = try #require(app.workbench.openBeside(TabURI.session(chat), in: "w", reuse: false))
        let gid = try #require(area.layout.group(of: tab.id))
        area.layout.groups[gid]?.selected = tab.id
        area.render()
        area.view.layoutSubtreeIfNeeded()
        return (try #require(area.groupViews[gid]), area, tab)
    }

    fileprivate func drag(_ tab: String, over view: NSView, x: CGFloat = 0.5) -> FileDrag {
        let at = NSPoint(x: view.bounds.width * x, y: view.bounds.height / 2)
        return FileDrag(at: view.convert(at, to: nil), .kelpTab, tab, .move)
    }
}

extension OneAtATime {
    /// A page's tab dropped in the middle of a chat's pane goes to the chat, which the hint says, and nothing moves. At
    /// a side the pane splits, and another tab, or one over no chat, comes into the pane.
    @Test(arguments: [
        (drags: "page", x: 0.5, over: "chat", gives: true), ("page", 0.1, "chat", false),
        ("file", 0.5, "chat", false), ("page", 0.5, "file", false), ("page", 0.5, "server's chat", false)
    ])
    func aPageDroppedInTheMiddleOfAChatGoesToIt(drags: String, x: CGFloat, over: String, gives: Bool) async throws {
        let server = over == "server's chat" ? try GiveRig.projectOnServer() : nil
        let rig = GiveRig(project: server?.path ?? "/tmp")
        defer {
            rig.done()
            if let server { try? FileManager.default.removeItem(at: server) }
        }
        let page = try await rig.page(), place = try #require(rig.app.workbench.place(of: page))
        let (view, area, chat) = try rig.pane(of: "c1")
        let file = area.layout.add(TabURI.file("/tmp/a.txt"), to: area.layout.group(of: place.tab))
        if over == "file" {
            let other = area.layout.add(TabURI.file("/tmp/b.txt"), to: view.groupId)
            area.layout.groups[view.groupId]?.selected = other.id
        }
        let dragged = drags == "page" ? place.tab : file.id, before = area.layout.groups.mapValues(\.tabs)
        let drag = rig.drag(dragged, over: view.container, x: x)

        #expect(view.draggingEntered(drag) == .move && !view.hint.isHidden)
        #expect(view.hint.subviews.isEmpty != gives)
        if gives {
            #expect(view.hint.pill.label.stringValue == "Give this page to Claude Code" && !view.hint.pill.isHidden)
            #expect(view.hint.pill.icon.image != nil)
            #expect(view.hint.frame == DropHint.across(view.container.frame))
            _ = view.draggingUpdated(rig.drag(dragged, over: view.container, x: 0.1))   // on to a side: no words there
            #expect(view.hint.pill.isHidden)
        }
        #expect(view.performDragOperation(drag))
        #expect(page.giving.grant?.session == (gives ? "c1" : nil))
        #expect((area.layout.groups.mapValues(\.tabs) == before) == gives)
        #expect(area.layout.groups[view.groupId]?.tabs.contains(chat) == true)
    }

    /// A page's tab held over a chat's tab in the same pane brings the chat forward, to be dropped there. Over another
    /// tab, over the chat in front, or dragging a file's tab, nothing comes forward.
    @Test(arguments: [
        (drags: "page", over: "c1", springs: true), ("page", "file", false), ("file", "c1", false),
        ("page", "in front", false)
    ])
    func aPageHeldOverAChatsTabBringsTheChatForward(drags: String, over: String, springs: Bool) async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let page = try await rig.page(), place = try #require(rig.app.workbench.place(of: page))
        let area = try #require(rig.app.workbench.editor), gid = try #require(area.layout.group(of: place.tab))
        let chat = area.layout.add(TabURI.session("c1"), to: gid)
        let file = area.layout.add(TabURI.file("/tmp/a.txt"), to: gid)
        let front = over == "in front" ? chat.id : place.tab
        area.layout.groups[gid]?.selected = front
        area.render()
        area.view.layoutSubtreeIfNeeded()
        let strip = try #require(area.groupViews[gid]).strip
        let button = try #require(strip.buttons.first { $0.item?.id == (over == "file" ? file.id : chat.id) })
        let drag = rig.drag(drags == "page" ? place.tab : file.id, over: button)
        #expect(strip.springLoadingEntered(drag) == (springs ? .enabled : .disabled))
        strip.springLoadingActivated(true, draggingInfo: drag)
        #expect(area.layout.groups[gid]?.selected == (springs ? chat.id : front))
        #expect(page.giving.grant == nil)   // only a drop gives
    }

    /// The chat that has a page says so over its terminal, which is lower by that line, until the page is taken back.
    /// It says nothing while the user still signs in.
    @Test(.timeLimit(minutes: 1)) func aChatWithAPageSaysSoOverItsTerminal() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let panes = try ["c1", "c2"].map { PaneView(session: try #require(rig.app.session($0)), app: rig.app) }
        let pane = panes[0]
        pane.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        let words = {
            pane.layoutSubtreeIfNeeded()
            return pane.lines.allSubviews(of: PointerButton.self).map(\.attributedTitle.string)
        }
        let top = { pane.ghostty.map { pane.bounds.height - $0.frame.maxY } }
        #expect(words().isEmpty && top() == 0)

        let tab = try await rig.page()
        tab.giving.signingIn = true
        tab.giving.grant = PageGrant(session: "c1", address: try #require(tab.page.url), sites: ["shop.example"])
        tab.listGiven()
        #expect(rig.app.extensions.all.chatLines.flatMap { $0("c1") }.isEmpty)
        tab.takeBack()

        tab.hand(to: "c1")
        #expect(tab.onScreen && words().isEmpty)   // the page says it itself while it is in sight
        rig.app.workbench.open("about:blank")   // another tab comes over the page
        #expect(try await waitFor { words() == ["Has shop.example", "Take Back"] })
        #expect(top() == pane.lines.frame.height && pane.lines.frame.height >= Metrics.contentBar)
        #expect(panes[1].lines.subviews.isEmpty)
        let buttons = pane.lines.allSubviews(of: PointerButton.self)
        #expect(rig.app.workbench.focusedTabId != rig.app.workbench.place(of: tab)?.tab)
        buttons[0].onClick?()
        #expect(rig.app.workbench.focusedTabId == rig.app.workbench.place(of: tab)?.tab)
        buttons[1].onClick?()
        #expect(tab.giving.grant == nil)
        #expect(try await waitFor { words().isEmpty && top() == 0 })
    }
}
