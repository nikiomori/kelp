import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

// The Artifacts panel with a chat in front: the pages the chat uses in full ink, the rest grey.

private func page(_ title: String, by session: String? = nil, url: String? = nil) -> ArtifactItem {
    ArtifactItem(
        slug: title, type: "doc", title: title, created: Date().timeIntervalSince1970 - 600, session: session, url: url,
        target: url ?? "/p/\(title)")
}

private func chat(_ id: String, pages: [String]? = nil, agent: String = Session.claudeAgent) -> Session {
    var chat = Session(
        id: id, worktreeId: "own", cwd: "/p", command: agent, agent: agent,
        createdAt: Date(timeIntervalSince1970: id == "a" ? 1 : 2))
    chat.pages = pages
    return chat
}

/// A chat uses the pages it made and those it touched. One that used none of the pages listed, and no chat at all,
/// leave the list as it is.
@Test(
    arguments: [
        (chat("a"), ["Made"]),
        (chat("a", pages: ["/p/Read"]), ["Made", "Read"]),
        (chat("b", pages: ["/p/Read", "/p/Gone"]), ["Read"]),
        (chat("b", pages: ["/p/Gone"]), nil),
        (chat("b"), nil),
        (nil, nil)
    ] as [(Session?, [String]?)])
func theChatsPagesAreThoseItMadeOrTouched(chat: Session?, used: [String]?) {
    let items = [page("Made", by: "a"), page("Read"), page("Other", by: "x")]
    #expect(ArtifactsPanel.used(items, by: chat) == used.map { Set($0.map { "/p/" + $0 }) })
}

/// A chat keeps each page once, and the latest 200.
@Test func aChatKeepsItsLatestPages() {
    var chat = chat("a")
    for n in 0..<201 { chat.use(page: "/p/\(n)") }
    chat.use(page: "/p/7")
    #expect(chat.pages?.count == 200 && chat.pages?.first == "/p/1" && chat.pages?.last == "/p/200")
}

extension OneAtATime {
    @MainActor private struct Panel {
        let app = AppModel(builtins: [])
        let panel: ArtifactsPanel, window: NSWindow

        init(_ items: [ArtifactItem], chats: [Session], front: String?) async throws {
            let folder = tmp().path
            app.repos = [Repo(id: "r", name: "Atlas", path: folder)]
            app.worktrees = [Worktree(id: "own", repoId: "r", branch: "main", path: folder, createdAt: .distantPast)]
            app.sessions = chats
            app.workbench.show(workspace: "own")
            app.workbench.lastSession = front
            panel = ArtifactsPanel(app: app)
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 500), styleMask: [.titled], backing: .buffered,
                defer: true)
            panel.view.frame = NSRect(x: 0, y: 0, width: 300, height: 500)
            window.contentView?.addSubview(panel.view)
            panel.viewDidAppear()
            app.land(ArtifactsEvent(worktree: "own", items: items))
            let panel = panel
            #expect(try await waitFor(10) { !panel.rows.isEmpty })
            for _ in 0..<5 { await mainActorTurns() }   // the first list marks its pages seen, and reloads
            for row in panel.rows.indices { _ = panel.table.rowView(atRow: row, makeIfNecessary: true) }
            panel.view.layoutSubtreeIfNeeded()
        }

        func cell(_ title: String) throws -> ArtifactCell {
            let row = try #require(panel.rows.indices.first { panel.item(at: $0)?.0.title == title })
            return try #require(panel.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ArtifactCell)
        }
        func looks() throws -> [String: ArtifactCell.Look] {
            let titles = panel.rows.indices.compactMap { panel.item(at: $0)?.0.title }
            return Dictionary(uniqueKeysWithValues: try titles.map { ($0, try cell($0).look) })
        }
    }

    /// Another chat in front turns its pages to full ink and the old chat's grey, in the rows that stand: the pen
    /// writes only the names that change, and under Reduce Motion they change at once.
    @Test(arguments: [false, true])
    func theListFollowsTheChatInFront(reduced: Bool) async throws {
        Motion.pinned = reduced
        defer { Motion.pinned = nil }
        let items = [page("Both"), page("Plan", by: "a"), page("Web", by: "b", url: "https://example.com/w")]
        let on = try await Panel(
            items, chats: [chat("a", pages: ["/p/Both"]), chat("b", pages: ["/p/Both"])], front: "a")
        #expect(try on.looks() == ["Both": .used, "Plan": .used, "Web": .quiet])
        let ink = SidebarInk.of(on.app), both = try on.cell("Both"), plan = try on.cell("Plan"),
            web = try on.cell("Web")
        #expect(plan.name.textColor == ink(.full) && web.name.textColor == ink(.dim))
        #expect(web.logo.map { $0.view.image === $0.grey } == true)
        #expect(web.when?.textColor == ink(.faint))
        #expect(plan.icon.accessibilityLabel() == "Used by this chat")
        #expect(web.icon.accessibilityLabel() != "Used by this chat")

        on.app.workbench.lastSession = "b"
        on.panel.paint(written: true)   // what the panel does a turn later, here while the pen still writes
        #expect(web.look == .used && plan.look == .quiet)
        #expect(both.look == .used && web.logo.map { $0.view.image === $0.colour } == true)
        #expect([both, plan, web].map { $0.pen.layer.superlayer != nil } == [false, !reduced, !reduced])
        // A grey name is in full ink under the pointer.
        plan.setHover(true)
        #expect(plan.name.textColor == ink(.full))
        plan.setHover(false)
        #expect(plan.name.textColor == ink(.dim))

        for _ in 0..<3 { await mainActorTurns() }   // the panel has seen the change by itself too
        on.app.workbench.lastSession = "a"
        #expect(try await waitFor(10) { web.look == .quiet && plan.look == .used })
        on.app.workbench.lastSession = "b"
        #expect(try await waitFor(10) { web.look == .used && plan.look == .quiet })

        // A terminal in front leaves the list on the workspace's newest agent chat.
        on.app.sessions.append(chat("t", agent: Session.shellAgent))
        on.app.workbench.lastSession = "t"
        for _ in 0..<3 { await mainActorTurns() }
        #expect(web.look == .used && plan.look == .quiet)
    }

    /// The open page, a page an agent works on and a title one of whose pages the chat used are never grey. With no
    /// page of the chat's in the list, no row is.
    @Test func whatIsNeverGrey() async throws {
        var busy = chat("b")
        busy.status = .working
        busy.page = SessionPage(target: "/p/Busy", doing: .reading, at: Date())
        var old = page("Twice")
        (old.slug, old.target, old.created) = ("old", "/p/old", old.created - 60)
        let items = [page("Mine", by: "a"), page("Busy"), page("Twice"), old, page("Open"), page("Other")]
        let on = try await Panel(items, chats: [chat("a", pages: ["/p/old"]), busy], front: "a")
        #expect(try on.looks() == ["Mine": .used, "Busy": .used, "Twice": .used, "Open": .quiet, "Other": .quiet])
        let row = try #require(on.panel.rows.indices.first { on.panel.item(at: $0)?.0.title == "Open" })
        on.panel.table.selectRowIndexes([row], byExtendingSelection: false)
        #expect(try on.cell("Open").look == .used && on.cell("Other").look == .quiet)
        on.panel.table.deselectAll(nil)
        #expect(try on.cell("Open").look == .quiet)
        // The chat reads another page: it joins the others.
        on.app.sessions[0].use(page: "/p/Other")
        #expect(try await waitFor(10) { try on.cell("Other").look == .used })
        on.app.workbench.lastSession = "b"
        #expect(try await waitFor(10) { try Set(on.looks().values) == [.plain] })
    }

    /// Another workspace's chat doesn't colour the rows of the one left, which stand until its own pages are listed.
    @Test func theRowsLeftBehindKeepTheirInk() async throws {
        let on = try await Panel([page("Mine", by: "a"), page("Other")], chats: [chat("a")], front: "a")
        let mine = try on.cell("Mine"), other = try on.cell("Other")
        on.app.workbench.show(workspace: "next")
        on.panel.paint(written: true)
        #expect(mine.look == .used && other.look == .quiet)
    }
}
