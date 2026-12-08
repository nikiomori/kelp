import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinServers
@testable import KelpApp
@testable import KelpKit

/// A project with a chat (Atlas), one with nothing under it (Beta), a folded server (beet) whose project doesn't show, a
/// server (kale) with its project showing, and Chats at the end. `coloured` gives the projects with nothing under them a
/// colour.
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
    vc.app.extensions.reload()   // the server headers are the Servers built-in's
    vc.refresh()
    vc.placeCards()
    return (vc, window)
}

/// The cards that aren't inside another, top to bottom.
private func outer(_ cards: [String: NSRect]) -> [(key: String, frame: NSRect)] {
    cards.filter { card in !cards.contains { $0.key != card.key && $0.value.contains(card.value) } }
        .map { (key: $0.key, frame: $0.value) }.sorted { $0.frame.minY < $1.frame.minY }
}

// The sidebar keeps its state in UserDefaults, the process's: one at a time.
extension OneAtATime {
    /// Every card starts 8 pt from the sidebar's edge and ends where the others end. A server's card round its
    /// projects reaches 2 pt past their cards.
    @Test func everyCardStartsAndEndsAtTheSameEdges() throws {
        try withCards("card", coloured: true) { _, cards in
            let atlas = try #require(cards["p:r1"])
            for (key, frame) in cards where key != "s:kale" {
                #expect(frame.minX == 8 && frame.maxX == atlas.maxX, "\(key): \(frame)")
            }
            let kale = try #require(cards["s:kale"]), web = try #require(cards["p:r4"])
            #expect(kale.minX == web.minX - 2 && kale.maxX == web.maxX + 2 && kale.maxY == web.maxY + 2)
        }
    }

    /// A one-line card is 36 pt tall at Large rows: a project's, a folded server's, Chats'.
    @Test func everyOneLineCardIsAsTallAsTheNext() throws {
        try withCards("card", coloured: true) { _, cards in
            for key in ["p:r2", "s:beet", "p:r4", "p:np"] {
                #expect(cards[key]?.height == 36, "\(key): \(String(describing: cards[key]))")
            }
        }
    }

    /// There is one step of 8 pt between any two cards: projects, servers and Chats.
    @Test func cardsStandOneStepApart() throws {
        try withCards("card", coloured: true) { _, cards in
            let order = outer(cards)
            #expect(order.map(\.key) == ["p:r1", "p:r2", "s:beet", "s:kale", "p:np"])
            for (above, below) in zip(order, order.dropFirst()) {
                #expect(below.frame.minY - above.frame.maxY == 8, "\(above.key) → \(below.key)")
            }
        }
    }

    /// In the Filled Card look every project is a card, one with nothing under it and no colour too.
    @Test func inTheFilledCardLookEveryProjectIsACard() throws {
        try withCards("card", coloured: false) { _, cards in
            #expect(Set(cards.keys) == ["p:r1", "p:r2", "s:beet", "s:kale", "p:r4", "p:np"])
        }
    }

    /// A server is a heading in the list's ink: its name grey in the list's font, its load only while connected. Its
    /// projects stand a step in, under a guide down from its icon, and it and they are on one faint band of the ink,
    /// with no stripes.
    @Test func aServerIsAGreyHeadingOverItsProjects() throws {
        try withCards("icon", coloured: false) { vc, cards in
            let o = vc.outline, ink = vc.ink ?? .of(vc.app)
            @MainActor func row(_ key: String) throws -> Int { o.row(forItem: try #require(vc.node(key))) }
            let heading = try #require(
                o.view(atColumn: 0, row: try row("h:kale"), makeIfNecessary: true) as? ServerHeader)
            heading.update()
            #expect(heading.title.textColor == ink(.dim) && heading.title.font == ink.font)
            #expect(heading.load.isHidden)
            let band = try #require(vc.cards["s:kale"])
            #expect(band.look.band == ink(.band) && band.layer?.borderWidth ?? 0 == 0)
            let webRow = o.rect(ofRow: try row("p:r4")), kale = try #require(cards["s:kale"])
            #expect(kale.minY < webRow.midY && kale.maxY > webRow.midY)   // the band runs on under its projects
            let web = o.frameOfCell(atColumn: 0, row: try row("p:r4")).minX
            let beta = o.frameOfCell(atColumn: 0, row: try row("p:r2")).minX
            #expect(web - beta == SidebarOutline.step)
            let guide = try #require(vc.guides["h:kale"])
            let head = try row("h:kale")
            let icon = o.frameOfCell(atColumn: 0, row: head).minX + SidebarCell.lead + Metrics.iconSlot / 2
            #expect(abs(guide.frame.midX - icon) <= 0.5 && guide.frame.minY == o.rect(ofRow: head).maxY)
            #expect(guide.frame.maxY > webRow.minY)
            #expect(vc.guides["h:beet"] == nil)   // folded: nothing under it
        }
    }

    /// A connected server's heading has its readings on a second line, a line taller than the other rows; one that
    /// isn't connected stays one line. Under the pointer its grey name comes up to full ink.
    @Test(arguments: [(true, false), (false, false), (true, true)])
    func aConnectedServerSaysItsReadingsUnderItsName(connected: Bool, pointer: Bool) async throws {
        let (vc, window) = try cardsSidebar("icon", coloured: false)
        defer { withExtendedLifetime(window) {} }
        let o = vc.outline, ink = vc.ink ?? .of(vc.app)
        await mainActorTurns()   // what the sidebar's setup left for later is done
        let head = o.row(forItem: try #require(vc.node("h:kale")))
        let before = o.rect(ofRow: head).height
        var stats = HostStats(host: "kale", connected: connected)
        (stats.cpu, stats.disk, stats.diskTotal) = (12, 93, 100)
        vc.app.land(HostEvent(stats: stats))
        await mainActorTurns()   // the sidebar follows the server by itself
        #expect(o.rect(ofRow: head).height - before == (connected ? TextSize.of(16) : 0))
        let heading = try #require(o.view(atColumn: 0, row: head, makeIfNecessary: true) as? ServerHeader)
        if pointer { heading.showHover(true) }
        heading.update()
        #expect(heading.load.isHidden == !connected)
        if connected { #expect(ServerHeader.spoken(heading.load.attributedStringValue) == "CPU 12%  Disk 93%") }
        #expect(heading.title.textColor == ink(pointer ? .full : .dim))
    }

    /// On the Icon, no project is a card, open or not: only the servers keep theirs.
    @Test func onTheIconOnlyServersAreCards() throws {
        try withCards("icon", coloured: false) { _, cards in
            #expect(Set(cards.keys) == ["s:beet", "s:kale"])
        }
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
            return o.row(forItem: try #require(node))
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
