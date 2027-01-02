import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A window with one screen, the chats `c1` and `c2` on it, and a page of the user's.
@MainActor
final class GiveRig {
    let app = AppModel(builtins: [Builtins.browser]), main: MainWindowController
    var pages: AgentPages { .of(app) }

    init(project: String = "/tmp") {
        _ = testHome
        _ = NSApplication.shared
        app.extensions.reload()
        main = MainWindowController(app: app)
        app.repos = [Repo(id: "p", name: "Pages", path: project)]
        app.worktrees = [Worktree(id: "w", repoId: "p", branch: "main", path: project)]
        app.sessions = ["c1", "c2"].map { id in
            var chat = Session(id: id, worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude")
            chat.title = id
            return chat
        }
        app.workbench.show(workspace: "w")
        BrowserTab.handBackWait = 1
        BrowserTab.navigationStarts = .zero   // a test whose command starts a navigation sets it back
    }

    /// A project on the server `box`, which the test removes.
    static func projectOnServer() throws -> URL {
        _ = testHome
        let project = URL(fileURLWithPath: Paths.root.path)
            .appendingPathComponent("remote/box/app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: project.appendingPathComponent(RemoteHost.marker))
        return project
    }

    func done() {
        BrowserTab.handBackWait = UIBrowser.wait - 10
        BrowserTab.navigationStarts = .milliseconds(150)
    }

    func page(_ html: String = "<p>Cart</p>", at url: String = "https://shop.example/checkout") async throws
        -> BrowserTab
    {
        let made = try #require(app.workbench.openBeside("about:blank#\(UUID().uuidString)", in: "w", reuse: false))
        let tab = try #require(app.workbench.content(made, in: "w") as? BrowserTab)
        try await show(html, at: url, in: tab)
        return tab
    }

    func show(_ html: String, at url: String, in tab: BrowserTab) async throws {
        tab.web.loadHTMLString(html, baseURL: URL(string: url))
        #expect(
            try await waitFor {
                guard tab.page.url?.absoluteString == url, !tab.web.isLoading else { return false }
                // The address is the new page's as soon as it is asked for, also while the tab's blank one still ends.
                let here = try? await tab.web.callAsyncJavaScript("return location.href", contentWorld: .page)
                return here as? String == url
            })
    }

    @discardableResult
    func run(
        _ action: BrowserAction, as chat: String = "c1", in screen: String = "w", _ args: [String: JSONValue] = [:]
    ) async throws -> JSONValue {
        let all = JSONValue.object(args.merging(["session": .string(chat)]) { $1 })
        return try await BrowserRequests(app: app).run(
            UIBrowserEvent(UIBrowser(action: action, args: all, worktreeId: screen), request: "give"))
    }
}

/// Agents that are installed as far as the app knows, and no pages visited, until it's gone.
@MainActor final class KnownPages {
    private let agents: KnownAgents, pages = BrowserHistory.pages
    init(_ agents: [String]) {
        self.agents = KnownAgents(agents)
        BrowserHistory.pages = .init()
    }
    func end() {
        agents.end()
        BrowserHistory.pages = pages
    }
    /// The pages visited, newest first.
    func visited(_ urls: [String]) { BrowserHistory.pages = .init(urls: urls) }
}

/// Two chats beside one of the user's own tabs, the first chat in use.
@MainActor struct ChatPagesRig {
    let halves: HalvesRig, area: EditorArea, place: BrowserPlace, own: String
    var bench: Workbench { halves.bench }

    init() throws {
        halves = try HalvesRig()
        area = try #require(halves.main.editors.current)
        area.open(TabURI.session("s1"))
        halves.see(.both)
        place = try #require(halves.bench.place as? BrowserPlace)
        place.restore()
        own = try #require(place.tabs.front)
    }
    func end() {
        halves.see(.chats)
        halves.end()
    }
    /// What the panes on screen show, in reading order.
    var chats: [String] {
        (area.layout.root?.sessions ?? []).filter { area.groupViews[$0]?.window != nil }
            .compactMap { area.layout.groups[$0]?.selectedTab?.uri }
    }
    /// What stands in the pages' half: a chat's page by its address, or the user's own tab.
    var beside: String? {
        let shown = place.pages.pages.first
        guard shown?.view.isDescendant(of: place.half) == true else { return nil }
        return shown === place.guest ? shown?.uri : shown.flatMap(place.id(of:))
    }
    func tab(_ uri: String) throws -> TabRef { try #require(area.layout.tab(uri: uri)) }
    /// A page an agent opens to work in.
    @discardableResult func opens(_ uri: String) throws -> TabRef {
        try #require(bench.openPage(uri, for: TabURI.agentPageSession(uri), in: "a"))
    }
    /// A page an agent opened in a pane for the user (`kelp open`).
    @discardableResult func shows(_ uri: String) throws -> TabRef {
        try #require(area.showAside(uri, split: .right))
    }
    func button(_ uri: String) throws -> TabButton {
        let tab = try tab(uri), gid = try #require(area.layout.group(of: tab.id))
        return try #require(area.groupViews[gid]?.strips.flatMap(\.buttons).first { $0.item?.id == tab.id })
    }
    /// The pane the user is in, as it is on screen.
    var pane: GroupView? { area.layout.focusedGroup.flatMap { area.groupViews[$0.id] } }
    private func uris(_ strip: TabStrip?) -> [String] {
        (strip?.buttons ?? []).compactMap { button in
            area.layout.allTabs.first { $0.id == button.item?.id }?.uri
        }
    }
    /// The tabs over the chat in use, and its pages in the row under them.
    var strip: [String] { uris(pane?.strip) }
    var pages: [String] { pane?.pages.isHidden == true ? [] : uris(pane?.pages.strip) }
    /// The user presses a tab over the chats, or the small picture of a chat's page.
    func press(_ uri: String) throws {
        halves.lay()
        let tab = try tab(uri)
        guard !area.layout.isSmall(tab.id) || pages.contains(uri) else {
            bench.showSmallPage(tab.id, workspace: "a")
            return halves.lay()
        }
        let button = try button(uri),
            at = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        button.mouseDown(with: halves.hand.event(.leftMouseDown, at))
        button.mouseUp(with: halves.hand.event(.leftMouseUp, at))
        halves.lay()
    }
}

/// The window with two chats, and a page beside them.
@MainActor final class LineRig {
    let known = KnownPages(["claude"]), halves: HalvesRig, place: BrowserPlace
    var app: AppModel { halves.app }
    init(sight: Sight = .both) throws {
        halves = try HalvesRig()
        for (index, title) in ["Dark mode", "Share a tide"].enumerated() { halves.app.sessions[index].title = title }
        place = BrowserPlace.made(halves.app)
        place.restore()
        halves.see(sight)
    }
    func end() {
        place.closeCommand()
        halves.see(.chats)
        halves.end()
        known.end()
    }
    func press(_ command: String) throws {
        halves.delegate.runCommand(halves.delegate.item(try #require(app.extensions.command(command))))
    }
    func chat(_ index: Int) -> ListedChat { place.openChats.first { $0.id == app.sessions[index].id }! }
}
