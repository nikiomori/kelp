import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A chat moved to another group of its project: what goes with it, where it can go, and that nothing it holds is lost.

private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-move-atlas")
private let other = Repo(id: "r2", name: "Borealis", path: "/tmp/kelp-move-borealis")
private func group(_ id: String, _ note: String = "", repo: Repo = atlas, path: String? = nil, at: Double) -> Worktree {
    Worktree(
        id: id, repoId: repo.id, branch: "main", path: path ?? repo.path, note: note,
        createdAt: Date(timeIntervalSince1970: at))
}
private let groups = [
    group("main", at: 1), group("release", "Release", at: 2), group("phone", "Phone", at: 3),
    group("branch", "merge-default", path: atlas.path + "/b", at: 4), group("far", repo: other, at: 5)
]
private func agent(_ id: String, _ worktree: String = "main", parent: String? = nil, title: String? = nil) -> Session {
    var session = Session(
        id: id, worktreeId: worktree, cwd: "/", command: "claude", agent: "claude", status: .idle, title: title ?? id)
    session.parent = parent
    return session
}
private func command(_ id: String, origin: String) -> Session {
    var session = Session(
        id: id, worktreeId: "main", cwd: "/", command: "make", agent: Session.customAgent, status: .working, title: id)
    session.origin = origin
    return session
}

@MainActor private func model(_ sessions: [Session]) -> AppModel {
    let app = AppModel(builtins: Builtins.tested)
    (app.repos, app.worktrees, app.sessions) = ([atlas, other], groups, sessions)
    return app
}

/// Opens a tab in a group, as `by` asked (nil: the user).
@MainActor @discardableResult
private func open(_ uri: String, in id: String = "main", by: [String] = [], _ app: AppModel) -> TabRef {
    let tab = app.workbench.layouts[id].add(uri)
    by.forEach { app.workbench.note(tab: tab.id, openedBy: $0, in: id) }
    return tab
}

/// A file's tab that notes whether it is edited.
@MainActor private final class Page: TabContent {
    let view = NSView(), uri: String, title = "Page", icon: NSImage? = nil, badge: TabBadge? = nil
    let toolTip: String? = nil, isEdited: Bool
    init(_ uri: String, edited: Bool = false) { (self.uri, isEdited) = (uri, edited) }
    func focus() {}
    func close() async -> Bool { true }
}

/// The chat takes its helpers, the terminals they started and the tabs they opened. What the user opened, what another
/// chat that stays opened too, another chat's own tab, and a helper in another folder stay.
@MainActor @Test func aChatTakesWhatItOpened() {
    let app = model([
        agent("a"), agent("helper", parent: "a"), agent("deep", parent: "helper"), agent("away", "branch", parent: "a"),
        agent("b"), command("build", origin: "helper"), command("mine", origin: "b")
    ])
    for id in ["b", "helper", "build", "a", "mine"] { open(TabURI.session(id), app) }
    open("file:///tmp/user.txt", app)
    open("file:///tmp/a.txt", by: ["a"], app)
    open("file:///tmp/both.txt", by: ["a", "b"], app)
    open("https://example.com", by: ["helper"], app)
    let moves = ChatMove.plan(["a"], to: "release", in: app)
    let uris = Dictionary(app.workbench.layouts["main"].allTabs.map { ($0.id, $0.uri) }) { first, _ in first }
    #expect(moves.map(\.sessions) == [["a", "helper", "deep", "build"]])
    #expect(
        moves[0].tabs.map { uris[$0] } == [
            "session:a", "session:helper", "session:build", "file:///tmp/a.txt", "https://example.com"
        ])
    // Both chats going, the tab both opened goes too, once. A chat already there has nothing to move.
    let both = ChatMove.plan(["a", "b"], to: "release", in: app)
    #expect(both.flatMap(\.tabs).filter { uris[$0] == "file:///tmp/both.txt" }.count == 1)
    #expect(ChatMove.plan(["a"], to: "main", in: app).isEmpty)
}

/// A chat goes to the groups on its project's folder, the project's own screen first; from a branch, nowhere.
@MainActor
@Test(arguments: [("main", ["release", "phone"]), ("phone", ["main", "release"]), ("branch", []), ("far", [])])
func aChatGoesOnlyWhereItsFilesAre(from: String, to: [String]) {
    let app = model([agent("a", from)])
    #expect(WorkspaceActions(app).places(for: "a").map(\.id) == to)
}

/// A file with unsaved edits is the same tab in the other group, loaded or not. One open there too isn't doubled: the
/// edited one stays, and one without edits closes.
@MainActor
@Test(
    arguments: [
        (edited: true, loaded: false, double: false, left: 0, there: 1), (true, true, false, 0, 1),
        (false, true, false, 0, 1), (true, false, true, 1, 1), (false, false, true, 0, 1)
    ])
func aFileHandedOverKeepsItsEdits(edited: Bool, loaded: Bool, double: Bool, left: Int, there: Int) throws {
    let app = model([]), host = EditorHost(app: app)
    let source = host.loadedBehind("main"), uri = "file:///tmp/kelp-move.txt"
    let tab = open(uri, app), content = Page(uri, edited: edited)
    source.contents[tab.id] = content
    if loaded { _ = host.loadedBehind("release").view }
    if double { open(uri, in: "release", app) }
    host.hand([tab.id], from: "main", to: "release")
    #expect(app.workbench.layouts["main"].allTabs.count == left)
    #expect(app.workbench.layouts["release"].allTabs.map(\.uri) == Array(repeating: uri, count: there))
    if !double { #expect(host.area("release")?.contents[tab.id] === content) }
    #expect((source.contents[tab.id] === content) == (left == 1))
}

/// News of a chat sent before the daemon heard of its move doesn't put it back while the move is on its way.
@MainActor @Test(arguments: [("release", "release"), (nil, "main")])
func oldNewsLeavesAMovingChatInItsNewGroup(moving: String?, shown: String) {
    let app = model([agent("a", moving ?? "main")])
    app.moving["a"] = moving
    var news = agent("a")
    (news.revision, news.status) = (2, .working)
    app.upsert(news)
    #expect(app.session("a")?.worktreeId == shown && app.session("a")?.status == .working)
}

/// Without a daemon every move is refused: the chat and its helper are back where they were.
@MainActor @Test func aRefusedMovePutsTheChatBack() async {
    _ = NSApplication.shared   // the refusal is said on a banner
    let app = model([agent("a"), agent("helper", parent: "a")])
    await WorkspaceActions(app).move(["a"], to: "release")
    #expect(app.sessions.map(\.worktreeId) == ["main", "main"])
}

extension OneAtATime {
    /// Held over a group's rows, a chat lands in that group, whichever row the pointer is on. Its own group, a branch
    /// and another project don't take it; the branch's rows are faint and its own aren't.
    @Test(
        arguments: [
            ("w:release", "release"), ("a:notes", "release"), ("a:pair", "phone"), ("w:main", nil), ("a:b", nil),
            ("a:merge", nil), ("p:r2", nil)
        ] as [(String, String?)])
    func aChatHeldOverAGroupLandsThere(over: String, lands: String?) throws {
        let sessions = [
            agent("a"), agent("b"), agent("notes", "release"), agent("more", "release"), agent("pair", "phone"),
            agent("merge", "branch")
        ]
        try withSidebar(repos: [atlas, other], worktrees: groups, sessions: sessions) { vc, o in
            let chat = try #require(vc.node("a:a")), target = try #require(vc.node(over))
            let written = try #require(vc.outlineView(o, pasteboardWriterForItem: chat) as? NSPasteboardItem)
            // The chat alone on a branch stays there; its row, which stands for the branch's, still moves in the list.
            let alone = vc.outlineView(o, pasteboardWriterForItem: try #require(vc.node("a:merge")))
            #expect((alone as? NSPasteboardItem)?.types == [SidebarController.rowType])
            let rect = o.rect(ofRow: o.row(forItem: target))
            let drag = FileDrag(
                at: o.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), SidebarController.chatType,
                try #require(written.string(forType: SidebarController.chatType)), .move)
            drag.draggingSource = o
            @MainActor func faint(_ key: String) throws -> Bool? {
                let row = o.row(forItem: try #require(vc.node(key)))
                return (o.rowView(atRow: row, makeIfNecessary: true) as? SidebarRowView)?.faint
            }
            for key in ["a:a", "a:b", "a:notes", "a:merge"] { _ = try faint(key) }
            vc.chatsLifted([chat])
            let taken = vc.outlineView(o, validateDrop: drag, proposedItem: nil, proposedChildIndex: 0)
            #expect(taken == (lands == nil ? [] : .move))
            #expect(vc.chatDrop(drag)?.group == lands)
            #expect(vc.chatDrag.map { Set($0.lights.keys) } == ["release", "phone"])
            #expect(try faint("a:a") == true && faint("a:merge") == true)
            #expect(try faint("a:b") == false && faint("a:notes") == false)
            vc.chatsDropped()
            #expect(try faint("a:merge") == nil && vc.chatDrag == nil)
        }
    }
}

extension OneAtATime {
    /// A drop moves the chat for the daemon too, its process going on, and the row is in the other group.
    @Test func aDroppedChatMovesWithItsProcess() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.connected = true
        let made = try #require(await rig.app.call(WorkspaceCreate(repoId: rig.project.id)))
        var chat = try #require(
            await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30")))
        chat.agent = "claude"   // only an agent has a row
        rig.app.sessions = [chat]
        rig.app.worktrees = [rig.workspace, made]
        let vc = SidebarController(app: rig.app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 600), styleMask: [.titled], backing: .buffered,
            defer: true)   // never shown
        window.contentViewController = vc
        vc.view.layoutSubtreeIfNeeded()
        let list = vc.outline, target = try #require(vc.node("w:" + made.id))
        let rect = list.rect(ofRow: list.row(forItem: target))
        let drag = FileDrag(
            at: list.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), SidebarController.chatType, chat.id, .move)
        drag.draggingSource = list
        #expect(vc.outlineView(list, acceptDrop: drag, item: target, childIndex: -1))
        func kept() async throws -> Session? {
            try await rig.client.call("session.list", as: [Session].self).first { $0.id == chat.id }
        }
        #expect(try await waitFor { try await kept()?.worktreeId == made.id })
        #expect(try await kept()?.pid == chat.pid)
        #expect(rig.app.session(chat.id)?.worktreeId == made.id)
        withExtendedLifetime(window) {}
    }

    /// The screen goes along with the chat it showed, and stays where it is for another one.
    @Test(arguments: [true, false]) func theScreenFollowsOnlyTheChatInFront(front: Bool) async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.connected = true
        let here = rig.workspace.id
        let made = try #require(await rig.app.call(WorkspaceCreate(repoId: rig.project.id)))
        rig.app.worktrees = [rig.workspace, made]
        var ids: [String] = []
        for _ in 0..<2 {
            ids.append(try #require(await rig.app.call(SessionCreate(worktreeId: here, command: "sleep 30"))).id)
        }
        #expect(try await waitFor { ids.allSatisfy { rig.app.session($0) != nil } })
        for id in ids { rig.app.workbench.layouts[here].add(TabURI.session(id)) }   // the second is in front
        await WorkspaceActions(rig.app).move([ids[front ? 1 : 0]], to: made.id)
        #expect(rig.app.session(ids[front ? 1 : 0])?.worktreeId == made.id)
        #expect(rig.app.workbench.workspaceId == (front ? made.id : here))
    }
}
