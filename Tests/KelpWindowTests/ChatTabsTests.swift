import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow
@testable import WorkbenchKit

/// Two chats in one workspace: Claude's "cart" with a helper it started and a command tab it ran, Codex's "pricing",
/// and a terminal.
@MainActor private func chats() -> AppModel {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    func add(_ id: String, _ agent: String, title: String = "", parent: String? = nil, origin: String? = nil) {
        var s = Session(id: id, worktreeId: "w", cwd: "/", command: agent, agent: agent, status: .idle, title: title)
        s.parent = parent
        s.origin = origin
        app.upsert(s)
    }
    add("cart", "claude", title: "Cart total is wrong")
    add("pricing", "codex", title: "Pricing page")
    add("helper", "claude", parent: "cart")
    add("build", Session.customAgent, origin: "cart")
    add("shell", Session.shellAgent)
    app.workbench.workspaceId = "w"
    return app
}

private func file(_ name: String, by: [String]? = nil) -> TabRef {
    var tab = TabRef(uri: TabURI.file("/tmp/shop/" + name))
    tab.by = by
    return tab
}

/// Which chat a tab stands for under the pointer, and whose tabs it is among. A helper counts with the chat that
/// started it, a terminal is no chat, and the latest opener is the one pointed at.
@MainActor
@Test(
    arguments: [
        (TabURI.file("/tmp/shop/cart.ts"), ["cart"], "cart", ["cart"]),
        (TabURI.file("/tmp/shop/shared.ts"), ["cart", "pricing"], "pricing", ["cart", "pricing"]),
        (TabURI.file("/tmp/shop/refunds.ts"), ["helper"], "cart", ["cart"]),
        (TabURI.file("/tmp/shop/notes.md"), ["shell"], nil, []),
        (TabURI.file("/tmp/shop/README.md"), nil, nil, []),
        (TabURI.agentPage("http://localhost:3000", session: "pricing"), nil, "pricing", ["pricing"]),
        (TabURI.session("cart"), nil, "cart", ["cart"]),
        (TabURI.session("helper"), nil, "cart", ["cart"]),
        (TabURI.session("build"), nil, "cart", ["cart"]),   // a command the chat ran
        (TabURI.session("shell"), nil, nil, [])
    ] as [(String, [String]?, String?, [String])])
func aTabBelongsToTheChatsThatOpenedIt(uri: String, by: [String]?, pointed: String?, of: [String]) {
    let tabs = ChatTabs(app: chats())
    var tab = TabRef(uri: uri)
    tab.by = by
    #expect(tabs.chat(pointedBy: tab) == pointed)
    #expect(["cart", "pricing"].filter { tabs.belongs(tab, to: $0) } == of)
}

/// `kelp open` records its asker on the tab it shows, the one already open too, latest last; a request with no asker
/// records nothing. The record is kept with the layout.
@MainActor @Test func kelpOpenRecordsWhoOpenedTheTab() throws {
    let app = chats()
    var layout = WorkspaceLayout()
    let readme = layout.add(TabURI.file("/tmp/shop/README.md"), to: nil)
    app.workbench.layouts["w"] = layout
    func open(_ uri: String, by: String?) {
        var event = UIEvent(UIOpen(uri: uri, worktreeId: "w"))
        event.by = by
        UIRequests(app).handle(event)
    }
    func openers() -> [String]? { app.workbench.layouts["w"].allTabs.first { $0.id == readme.id }?.by }
    open(TabURI.file("/tmp/shop/README.md"), by: nil)
    #expect(openers() == nil)
    open(TabURI.file("/tmp/shop/README.md", line: 3), by: "cart")
    #expect(openers() == ["cart"])
    open(TabURI.file("/tmp/shop/README.md"), by: "pricing")
    open(TabURI.file("/tmp/shop/README.md"), by: "cart")
    #expect(openers() == ["pricing", "cart"])
    let saved = try JSONDecoder().decode(
        WorkspaceLayout.self, from: JSONEncoder().encode(app.workbench.layouts["w"]))
    #expect(saved.allTabs.first?.by == ["pricing", "cart"])
    let old = try JSONDecoder().decode(TabRef.self, from: Data(#"{"id":"t","uri":"file:///a"}"#.utf8))
    #expect(old.by == nil)   // a layout saved before has no openers
}

/// The chat in front's tabs are lit; the pointer resting on another chat moves the light there, and its leaving brings
/// it back. A pointer that passes over without resting moves nothing.
@MainActor @Test func theLightFollowsTheFocusAndThePointer() {
    let app = chats(), bench = app.workbench
    var layout = WorkspaceLayout()
    let own = layout.add(TabURI.session("cart"), to: nil), cart = layout.add(TabURI.file("/tmp/shop/cart.ts"), to: nil)
    let readme = layout.add(TabURI.file("/tmp/shop/README.md"), to: nil)
    let price = layout.add(TabURI.file("/tmp/shop/pricing.tsx"), to: nil)
    bench.layouts["w"] = layout
    bench.note(tab: cart.id, openedBy: "cart", in: "w")
    bench.note(tab: price.id, openedBy: "pricing", in: "w")
    func lit() -> Set<String> {
        bench.litChat(in: "w").map { ChatTabs(app: app).tabs(of: $0, in: "w") } ?? []
    }
    bench.lastSession = "helper"   // a helper's tab: its chat is in front
    #expect(lit() == [own.id, cart.id])
    bench.point(at: "pricing")
    #expect(lit() == [own.id, cart.id])   // not yet: the pointer hasn't rested
    bench.pointing.flush()
    #expect(lit() == [price.id])
    #expect(!lit().contains(readme.id))
    bench.point(at: nil)
    bench.pointing.flush()
    #expect(lit() == [own.id, cart.id])
    bench.point(at: "pricing")
    bench.point(at: nil)   // passed over
    bench.pointing.flush()
    #expect(bench.pointed == nil)
}

/// At rest every tab is in ink. While the pointer rests on a chat, its tabs keep their ink and the others, the chosen
/// one too, are a step down, as the sidebar's rows are.
@MainActor @Test func outOfTheLightATabIsDim() {
    let strip = TabStrip()
    strip.set(
        ["a", "b", "c"].map { TabStrip.Item(id: $0, title: $0, toolTip: nil) }, selected: "a")
    strip.lit = ["b"]
    #expect(strip.buttons.map { $0.title.textColor } == [.labelColor, .labelColor, .labelColor])
    strip.pointing = true
    let dim = strip.buttons[0].shade(.dim)
    #expect(strip.buttons.map { $0.title.textColor } == [dim, .labelColor, dim])
    strip.pointing = false
    #expect(strip.buttons[2].title.textColor == .labelColor)
}

/// A tab a chat opened says so in its tooltip, after what the tooltip said before.
@MainActor @Test func aTabsTooltipNamesTheChatThatOpenedIt() {
    let area = EditorArea(app: chats(), workspaceId: "w")
    let item = TabStrip.Item(id: "t", title: "cart.ts", toolTip: "/tmp/shop/cart.ts")
    #expect(
        area.openedBy(item, file("cart.ts", by: ["cart"])).toolTip == "/tmp/shop/cart.ts\nOpened by Cart total is wrong"
    )
    #expect(area.openedBy(item, file("README.md")).toolTip == "/tmp/shop/cart.ts")
}

extension OneAtATime {
    /// While the pointer rests on a chat, the other chats' names go grey, the row you're on too; the chat's own row
    /// keeps its ink.
    @MainActor @Test func theOtherChatsGoGreyWhileThePointerRestsOnOne() throws {
        let sessions = ["cart", "pricing"].map {
            Session(id: $0, worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .idle, title: $0)
        }
        let project = Repo(id: "r1", name: "Shop", path: "/tmp/kelp-light-shop")
        let screen = Worktree(id: "w1", repoId: "r1", branch: "main", path: project.path)
        try withSidebar(repos: [project], worktrees: [screen], sessions: sessions) { vc, o in
            @MainActor func cells() -> [String: SidebarCell] {
                var out: [String: SidebarCell] = [:]
                for row in 0..<o.numberOfRows {
                    if let cell = o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell,
                        case .agent(let id) = cell.node.kind
                    {
                        out[id] = cell
                    }
                }
                return out
            }
            vc.app.workbench.pointed = "pricing"
            cells().values.forEach { $0.showLight() }
            let shown = cells()
            #expect(shown["cart"]?.outOfLight == true && shown["pricing"]?.outOfLight == false)
            #expect(shown["cart"]?.title.textColor == shown["cart"]?.ink(.dim))
            #expect(shown["pricing"]?.title.textColor == shown["pricing"]?.ink(.full))
            vc.app.workbench.pointed = nil
            cells().values.forEach { $0.showLight() }
            #expect(cells()["cart"]?.title.textColor == cells()["cart"]?.ink(.full))
        }
    }
}

extension OneAtATime {
    /// An editor area lights the tabs of the chat in front in its strips, and moves the light when the pointer rests
    /// on another chat.
    @MainActor @Test func anAreaLightsTheTabsOfTheChatInFront() async throws {
        _ = NSApplication.shared
        let rig = BareApp(), wid = rig.workspace.id, folder = tmp().path
        for name in ["a", "b"] {
            try name.write(toFile: "\(folder)/\(name).txt", atomically: true, encoding: .utf8)
        }
        for (id, agent) in [("chat", "claude"), ("other", "codex")] {
            rig.app.upsert(
                Session(id: id, worktreeId: wid, cwd: "/", command: agent, agent: agent, status: .idle, title: id))
        }
        rig.app.workbench.workspaceId = wid
        rig.app.workbench.lastSession = "chat"
        let area = EditorArea(app: rig.app, workspaceId: wid)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = area.view
        area.open(TabURI.file(folder + "/a.txt"))
        area.open(TabURI.file(folder + "/b.txt"))
        let a = try #require(area.layout.tab(uri: TabURI.file(folder + "/a.txt")))
        rig.app.workbench.note(tab: a.id, openedBy: "chat", in: wid)
        func lit() -> Set<String> { area.groupViews.values.reduce(into: []) { $0.formUnion($1.strip.lit) } }
        #expect(try await waitFor(2) { lit() == [a.id] })
        rig.app.workbench.pointed = "other"
        #expect(try await waitFor(2) { lit().isEmpty })
        withExtendedLifetime(window) {}
    }
}
