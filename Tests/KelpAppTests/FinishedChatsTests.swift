import Agents
import AppKit
import Core
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import Daemon
@testable import KelpKit

// A chat whose goal's task was merged: its tick in the sidebar, the strip over its field, and its row under Done Today.

/// The chat's page, never shown on screen.
@MainActor private func page(_ id: String, _ app: AppModel) -> NSHostingView<some View> {
    let model = ChatModel(id: id, app: app)
    model.show(.init(turns: [.init(id: "q", role: .user, text: "Split it")], more: false, known: true))
    return NSHostingView(
        rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle())
            .frame(width: 700, height: 500))
}

/// The strip's words and buttons that `page` shows.
@MainActor private func strip(_ page: NSView) -> [String] {
    page.layoutSubtreeIfNeeded()
    let words = spoken(in: page).compactMap(\.spokenWords)
    return words.filter {
        $0.hasPrefix("In ") || $0.hasPrefix("Finished, ") || ["Keep Open", "Close Chat"].contains($0)
    }
}

/// The strip names the project's own branch and the time, and is there only for a finished chat that rests.
@MainActor
@Test(
    arguments: [
        (true, .done, true), (true, .paused, true), (true, .working, false), (true, .waiting, false),
        (false, .done, false)
    ] as [(Bool, AgentStatus, Bool)])
func aFinishedChatSaysSoOverItsField(landed: Bool, status: AgentStatus, says: Bool) {
    let bare = BareApp(), at = Date(timeIntervalSince1970: 1_800_000_000)
    var chat = Session(
        id: "a", worktreeId: bare.workspace.id, cwd: bare.repo, command: "claude", agent: "claude", status: status)
    chat.landed = landed ? at : nil
    bare.app.repos = [bare.project]
    bare.app.repos[0].baseBranch = "trunk"
    bare.app.worktrees = [bare.workspace]
    bare.app.sessions = [chat]
    let words = ["In trunk", "Finished, \(LimitStop.clock(at))", "Keep Open", "Close Chat"]
    #expect(strip(page("a", bare.app)) == (says ? words : []))
}

/// A put-away chat of a goal's task is done today beside the goal that goes on, where a chat of its that is open has its
/// place under the goal. Pointed at, it says what a click does. Its project is known once its workspace isn't.
@MainActor @Test(arguments: [(true, nil), (false, nil), (false, "site")] as [(Bool, String?)])
func aPutAwayChatIsDoneToday(listed: Bool, elsewhere: String?) throws {
    let (app, model) = madeUpGoals(), at = Date()
    let i = try #require(app.sessions.firstIndex { $0.id == "names" })
    (app.sessions[i].status, app.sessions[i].worktreeId) = (.paused, "split")
    (app.sessions[i].createdAt, app.sessions[i].statusAt) = (.distantPast, .distantPast)
    model.history["names"] = nil
    changeGoal(app, "stations") {
        ($0.tasks[1].state, $0.tasks[1].worktreeId, $0.tasks[1].repoId) = (.merged, "split", elsewhere)
    }
    var group = Worktree(id: "split", repoId: "harbour-api", branch: "split", path: "/tmp/og/split")
    app.worktrees.append(group)
    func row() -> OverviewCard? {
        OverviewDesk(model.cards, app: app, since: model.today).finished.first { $0.id == "names" }
    }
    #expect(row() == nil)
    app.sessions[i].landed = at
    #expect(row() == nil)
    app.worktrees.removeLast()
    group.archived = true
    if listed { app.worktrees.append(group) }
    let card = try #require(row())
    #expect(FinishedChat.line(card, back: false) == "\(elsewhere ?? "harbour-api"), \(LimitStop.clock(at))")
    #expect(FinishedChat.line(card, back: true) == "Bring Back")
    app.sessions[i].landed = Date(timeIntervalSinceNow: -3 * 86400)
    #expect(row() == nil)   // that was another day
}

extension OneAtATime {
    /// The tick is on a finished chat's row while it rests, and is spoken with it.
    @Test func aFinishedChatHasATickInTheSidebar() throws {
        let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-screen-atlas")
        let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
        let chat = Session(
            id: "one", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .done, title: "One")
        try withSidebar(repos: [atlas], worktrees: [own], sessions: [chat]) { vc, outline in
            @MainActor func cell() throws -> SidebarCell {
                let cells = (0..<outline.numberOfRows).compactMap {
                    outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell
                }
                let found = try #require(cells.first { $0.node.kind == .agent("one") })
                found.update()
                return found
            }
            try #expect(cell().finishedMark.isHidden)
            vc.app.sessions[0].landed = Date()
            let ticked = try cell()
            #expect(!ticked.finishedMark.isHidden && ticked.finishedMark.toolTip == "In main")
            #expect(ticked.accessibilityLabel()?.contains("In main") == true)
            vc.app.sessions[0].status = .working
            try #expect(cell().finishedMark.isHidden)
        }
    }

    /// Keep Open takes the strip away for good. Close Chat puts the chat away with its workspace, and its row under Done
    /// Today brings both back.
    @Test(arguments: [true, false]) func theStripsTwoButtons(keeps: Bool) async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        var fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
        fake.quietSeconds = 3600
        try AgentManifest.saveOverride(fake, dir: Paths.agents(in: rig.root))
        let app = rig.app, client = rig.client
        let made = WorktreeCreate(repoId: rig.project.id, branch: "split", setup: false)
        let group = try await client.call(made).worktree
        let id = try await client.call(SessionCreate(worktreeId: group.id, agent: "fake")).id
        _ = try await client.call(SessionHook(id: id, event: "done"))
        #expect(try await waitFor(10) { rig.daemon.sessions.existing(id)?.snapshot.status == .done })
        try rig.daemon.sessions.edit(id) { $0.landed = Date() }
        var chat: Session? { app.sessions.first { $0.id == id } }
        #expect(try await waitFor(10) { chat?.finishedAt != nil && app.worktree(group.id) != nil })
        let page = page(id, app)
        func press(_ name: String) throws {
            page.layoutSubtreeIfNeeded()
            try #require(spoken(in: page).first { $0.spokenWords == name }).spokenPress()
        }
        func isArchived() async throws -> Bool? {
            try await client.call(WorktreeList(repoId: rig.project.id, archived: true)).first { $0.id == group.id }?
                .archived
        }
        guard !keeps else {
            try press("Keep Open")
            #expect(try await waitFor(10) { chat?.landed == nil && chat?.userWrote == true })
            #expect(strip(page).isEmpty)
            return
        }
        try press("Close Chat")
        #expect(try await waitFor(10) { chat.map { OverviewDesk.isPutAway($0, app) } == true })
        #expect(try await isArchived() == true)
        await OverviewDesk.open(try #require(chat), app)
        #expect(try await isArchived() != true)
        #expect(try await waitFor(10) { chat.map { OverviewDesk.isPutAway($0, app) } == false })
    }
}
