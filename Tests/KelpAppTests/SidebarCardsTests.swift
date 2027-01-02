import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinServers
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// This Mac's projects under its heading: one with a chat (Atlas), one with nothing under it (Beta); then a folded
/// server (beet) whose project doesn't show, and a server (kale) with its project showing; and Chats in its own list
/// under them. `coloured` gives the projects with nothing under them a colour.
@MainActor private func withCards(
    _ look: String, coloured: Bool, _ check: @MainActor (SidebarController, [String: NSRect]) throws -> Void
) throws {
    let (vc, window) = try cardsSidebar(look, coloured: coloured)
    try withExtendedLifetime(window) { try check(vc, vc.cards.mapValues(\.frame)) }
}

/// The sidebar `withCards` checks, with the window to keep while it is used.
@MainActor private func cardsSidebar(_ look: String, coloured: Bool) throws -> (SidebarController, NSWindow) {
    func remote(_ host: String, _ name: String) throws -> String {
        let folder = Paths.root.appendingPathComponent("remote/\(host)/\(name)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: host, path: "/srv/\(name)")).write(
            to: folder.appendingPathComponent(RemoteHost.marker))
        return folder.path
    }
    let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-cards-atlas")
    let repos = [
        atlas, Repo(id: "r2", name: "Beta", path: "/tmp/kelp-cards-beta"),
        Repo(id: "r3", name: "infra", path: try remote("beet", "infra")),
        Repo(id: "r4", name: "web", path: try remote("kale", "web")),
        Repo(id: "np", name: "Chats", path: NoProject.path)
    ]
    let chat = Session(worktreeId: "a", cwd: "/", command: "claude", agent: "claude", status: .working, title: "One")
    let (vc, _, window) = try makeSidebar(
        repos: repos, worktrees: [Worktree(id: "a", repoId: "r1", branch: "main", path: atlas.path)],
        sessions: [chat],
        settings: ["workbench.sidebar.rowHeight": "large", "workbench.sidebar.projectColor": .string(look)])
    if coloured { for id in ["r2", "r4", "np"] { vc.app.arrangement.projectColors[id] = .blue } }
    vc.collapsed.insert("h:beet")
    vc.app.extensions.reload()   // the machines' headers are the Servers built-in's
    for list in [vc, vc.chats].compactMap({ $0 }) {
        list.refresh()
        list.placeCards()
    }
    return (vc, window)
}

/// The cards that aren't inside another, top to bottom.
private func outer(_ cards: [String: NSRect]) -> [(key: String, frame: NSRect)] {
    cards.filter { card in !cards.contains { $0.key != card.key && $0.value.contains(card.value) } }
        .map { (key: $0.key, frame: $0.value) }.sorted { $0.frame.minY < $1.frame.minY }
}

// The sidebar keeps its state in UserDefaults, the process's: one at a time.
extension OneAtATime {
    /// Every card is 8 pt in from both of the sidebar's edges, on this Mac and on a server, and its rows end inside it. A
    /// one-line one (a project's here, on a server, Chats') is 36 pt tall at Large rows, and 8 pt stand between two
    /// cards of one machine; a machine's heading comes between machines.
    @Test func everyCardStandsOnTheSameEdgesAndStep() throws {
        try withCards("card", coloured: true) { vc, cards in
            let o = vc.outline
            for (key, frame) in cards {
                #expect(frame.minX == 8 && frame.maxX == o.bounds.width - 8, "\(key): \(frame)")
                let row = o.row(forItem: try #require(vc.node(key)) as SidebarController.Node)
                #expect(o.frameOfCell(atColumn: 0, row: row).maxX < frame.maxX, "\(key)")
            }
            for key in ["p:r2", "p:r4"] {
                #expect(cards[key]?.height == 36, "\(key): \(String(describing: cards[key]))")
            }
            let chats = try #require(vc.chats), own = try #require(chats.cards["p:np"]?.frame)
            #expect(own.minX == 8 && own.maxX == chats.outline.bounds.width - 8 && own.height == 36, "\(own)")
            let order = outer(cards)
            #expect(order.map(\.key) == ["p:r1", "p:r2", "p:r4"])
            for (above, below) in zip(order, order.dropFirst()).dropLast() {
                #expect(below.frame.minY - above.frame.maxY == 8, "\(above.key) → \(below.key)")
            }
        }
    }

    /// A look picked while the list shows moves the ends of the rows on screen with it: 8 pt further in on a card.
    @Test func aRowsEndFollowsTheLook() throws {
        try withCards("icon", coloured: false) { vc, _ in
            let o = vc.outline, row = o.row(forItem: try #require(vc.node("p:r2")) as SidebarController.Node)
            let cell = try #require(o.view(atColumn: 0, row: row, makeIfNecessary: true))
            let plain = cell.frame.maxX
            for (look, end) in [("card", plain - 8), ("icon", plain)] {
                vc.app.settings.set(SettingKeys.projectColor, look)
                vc.updateVisibleCells()
                #expect(cell.frame.maxX == end, "\(look)")
            }
        }
    }

    /// In the Filled Card look every project is a card, one with nothing under it and no colour too; a machine's
    /// heading never is.
    @Test func inTheFilledCardLookEveryProjectIsACard() throws {
        try withCards("card", coloured: false) { vc, cards in
            #expect(Set(cards.keys) == ["p:r1", "p:r2", "p:r4"])
            let chats = try #require(vc.chats)
            #expect(Set(chats.cards.keys) == ["p:np"])
        }
    }

    /// Every machine is a heading in the list's ink, this Mac's first with its readings: the name grey in the list's
    /// font, a server's load only while connected. Its projects stand level with it, with no band or guide, and a line
    /// stands over every heading but this Mac's, a gap's air on each side.
    @Test func everyMachineIsAGreyHeadingOverItsProjects() throws {
        try withCards("icon", coloured: false) { vc, _ in
            let o = vc.outline, ink = vc.ink ?? .of(vc.app)
            @MainActor func row(_ key: String) throws -> Int {
                o.row(forItem: try #require(vc.node(key)) as SidebarController.Node)
            }
            @MainActor func heading(_ key: String) throws -> ServerHeader {
                let view = o.view(atColumn: 0, row: try row(key), makeIfNecessary: true) as? ServerHeader
                try #require(view).update()
                return try #require(view)
            }
            #expect(vc.roots.map(\.key) == ["s:" + TabURI.overview, "h:", "p:r1", "p:r2", "h:beet", "h:kale", "p:r4"])
            let mac = try heading("h:"), kale = try heading("h:kale")
            #expect(mac.title.stringValue == "This Mac" && !mac.load.isHidden)
            #expect(kale.title.textColor == ink(.dim) && kale.title.font == ink.font && kale.load.isHidden)
            let web = o.frameOfCell(atColumn: 0, row: try row("p:r4")).minX
            #expect(web == o.frameOfCell(atColumn: 0, row: try row("p:r2")).minX)
            #expect(vc.guides["h:kale"] == nil && vc.guides["h:"] == nil)
            #expect(vc.pads(try #require(vc.node("h:"))).top == Metrics.gap)   // under Agents Overview's row
            for (key, ruled) in [("h:", false), ("h:beet", true), ("h:kale", true), ("p:r4", false)] {
                let view = o.rowView(atRow: try row(key), makeIfNecessary: true) as? SidebarRowView
                #expect(view?.rule == ruled, "\(key)")
                #expect((view?.pads.top == SidebarRowView.ruled) == ruled, "\(key)")
            }
        }
    }

    /// A connected server's heading has its readings as bars at its line's end and stays one line tall; one that isn't
    /// connected has none. Under the pointer its grey name comes up to full ink and its "+" comes in after the bars.
    @Test(arguments: [(true, false), (false, false), (true, true)])
    func aConnectedServerShowsItsReadingsOnItsLine(connected: Bool, pointer: Bool) async throws {
        let (vc, window) = try cardsSidebar("icon", coloured: false)
        defer { withExtendedLifetime(window) {} }
        let o = vc.outline, ink = vc.ink ?? .of(vc.app)
        await mainActorTurns()   // what the sidebar's setup left for later is done
        let head = o.row(forItem: try #require(vc.node("h:kale")) as SidebarController.Node)
        let before = o.rect(ofRow: head).height
        var stats = HostStats(host: "kale", connected: connected)
        (stats.cpu, stats.disk, stats.diskTotal) = (12, 93, 100)
        vc.app.land(HostEvent(stats: stats))
        await mainActorTurns()   // the heading follows the server by itself
        #expect(o.rect(ofRow: head).height == before)
        let heading = try #require(o.view(atColumn: 0, row: head, makeIfNecessary: true) as? ServerHeader)
        Motion.pinned = true   // the + comes in at once, so the row is where it ends
        defer { Motion.pinned = nil }
        if pointer { heading.showHover(true) }
        heading.update()
        heading.layoutSubtreeIfNeeded()
        let name = heading.convert(heading.title.bounds, from: heading.title)
        #expect(abs(name.midY - heading.bounds.midY) <= 1)
        #expect(heading.load.isHidden == !connected)
        if connected {
            #expect(heading.load.shares == [0.12, nil, 0.93])
            let bars = heading.convert(heading.load.bounds, from: heading.load)
            let plus = heading.convert(heading.add.bounds, from: heading.add)
            #expect(abs(bars.midY - name.midY) <= 1 && bars.minX >= name.maxX)
            if pointer { #expect(plus.minX >= bars.maxX) } else { #expect(bars.maxX == heading.bounds.maxX) }
        }
        #expect(heading.title.textColor == ink(pointer ? .full : .dim))
        #expect(heading.add.isHidden == !pointer)
    }

    /// This Mac's name hangs from its row's top, where the list's own inset is the room over it, and its "+" shows
    /// whole though it reaches past the row.
    @Test func thisMacsNameHangsFromTheTop() throws {
        try withCards("icon", coloured: false) { vc, _ in
            let row = vc.outline.row(forItem: try #require(vc.node("h:")) as SidebarController.Node)
            let view = vc.outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? ServerHeader
            let heading = try #require(view)
            heading.showHover(true)
            heading.layoutSubtreeIfNeeded()
            let name = heading.convert(heading.title.bounds, from: heading.title)
            #expect(abs(heading.bounds.maxY - name.midY - TextSize.of(16) / 2) <= 1)
            let rowView = try #require(vc.outline.rowView(atRow: row, makeIfNecessary: true))
            let plus = rowView.convert(heading.add.bounds, from: heading.add)
            #expect(!rowView.clipsToBounds || rowView.bounds.contains(plus))
        }
    }

    /// Under the pointer a server's "+" comes in as a project's does: it fades in where it stands while the bars glide
    /// out of its way, and nothing moves up or down. They jumped 28 pt in one frame; gliding, the taller + would have
    /// carried the line 3 pt down and back.
    @Test func aServersPlusComesInAsAProjectsDoes() async throws {
        let (vc, window) = try cardsSidebar("icon", coloured: false)
        defer { withExtendedLifetime(window) {} }
        await mainActorTurns()
        var stats = HostStats(host: "kale", connected: true)
        (stats.cpu, stats.disk, stats.diskTotal) = (12, 93, 100)
        vc.app.land(HostEvent(stats: stats))
        await mainActorTurns()
        let row = vc.outline.row(forItem: try #require(vc.node("h:kale")) as SidebarController.Node)
        let heading = try #require(vc.outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? ServerHeader)
        heading.update()
        heading.layoutSubtreeIfNeeded()
        heading.load.wantsLayer = true
        let level = heading.convert(heading.load.bounds, from: heading.load).midY
        Motion.pinned = false
        defer { Motion.pinned = nil }
        heading.showHover(true)
        #expect(heading.add.layer?.animation(forKey: "fadeIn") != nil)
        #expect(heading.load.layer?.animationKeys()?.isEmpty == false)
        #expect(heading.convert(heading.load.bounds, from: heading.load).midY == level)
    }

    /// A folded machine's heading shows the logos of its chats that have something going on; open, it shows none.
    @Test func aFoldedMachineShowsItsChatsLogos() throws {
        try withCards("icon", coloured: false) { vc, _ in
            @MainActor func mac() throws -> ServerHeader {
                let row = vc.outline.row(forItem: try #require(vc.node("h:")) as SidebarController.Node)
                let view = vc.outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? ServerHeader
                try #require(view).update()
                return try #require(view)
            }
            #expect(try mac().faces.isHidden)
            vc.foldHost("")
            #expect(vc.collapsed.contains("h:") && vc.node("p:r1") == nil)
            let faces = try mac().faces
            #expect(!faces.isHidden && faces.arrangedSubviews.filter { $0 is AgentFace }.count == 1)
        }
    }

    /// A click on a machine's heading picks it, which opens its tab (`openServer`), this Mac's as a server's, and leaves
    /// its projects where they are: its chevron folds them.
    @Test(arguments: ["", "kale"])
    func aClickOnAMachineOpensItsTab(host: String) throws {
        try withCards("icon", coloured: false) { vc, _ in
            let node = try #require(vc.node("h:" + host))
            #expect(vc.outlineView(vc.outline, shouldSelectItem: node))
            vc.pressed(node)
            #expect(!vc.collapsed.contains("h:" + host))
        }
    }

    /// On the Icon look no row is a card, a machine's heading included.
    @Test func onTheIconNoRowIsACard() throws {
        try withCards("icon", coloured: false) { _, cards in #expect(cards.isEmpty) }
    }
}

/// ⌥-click on a project's arrow folds every project, or opens them all, as the clicked one goes. Collapse Other Projects
/// folds the rest and leaves its own project as it is.
@MainActor @Test func projectsFoldAllTogetherOrAllButOne() throws {
    let repos = ["Atlas", "Beta", "Cedar"].enumerated().map {
        Repo(id: "r\($0.offset)", name: $0.element, path: tmp().path)
    }
    let worktrees = repos.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
    try withSidebar(repos: repos, worktrees: worktrees, sessions: []) { vc, o in
        vc.collapsed = []
        @MainActor func row(_ key: String) throws -> Int {
            let node = vc.node(key)
            return o.row(forItem: try #require(node) as SidebarController.Node)
        }
        @MainActor func cell(_ key: String) throws -> SidebarCell {
            let view = o.view(atColumn: 0, row: try row(key), makeIfNecessary: true)
            return try #require(view as? SidebarCell)
        }
        try cell("p:r1").acted(option: true)
        #expect(vc.collapsed == ["p:r0", "p:r1", "p:r2"])
        try cell("p:r1").acted(option: true)   // folded now, so they all open
        #expect(vc.collapsed.isEmpty)
        try cell("p:r1").acted(option: false)   // a plain click folds its own
        #expect(vc.collapsed == ["p:r1"])
        let rect = o.rect(ofRow: try row("p:r0")), at = o.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let click = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(o.menu(for: click))
        vc.menuNeedsUpdate(menu)
        let item = try #require(menu.items.first { $0.title == "Collapse Other Projects" })
        menu.performActionForItem(at: menu.index(of: item))
        #expect(vc.collapsed == ["p:r1", "p:r2"])
    }
}
