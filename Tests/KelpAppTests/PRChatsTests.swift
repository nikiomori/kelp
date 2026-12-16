import AppKit
import Core
import DesignKit
import Testing

@testable import BuiltinIssues
@testable import KelpApp
@testable import KelpKit

// The agents on a pull request: the chats in its folder, on a line of their own in the PR's row and as the first
// button of its tab, in the sidebar's ink.

@MainActor private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

private func chat(_ id: String, _ status: AgentStatus, unread: Bool = false, in folder: String = "w") -> Session {
    var chat = Session(id: id, worktreeId: folder, cwd: "/", command: "claude", agent: "claude", status: status)
    chat.unread = unread
    return chat
}

private func pull(failed: Int = 0) -> GitHub.PullRequest {
    var pr = GitHub.PullRequest(
        number: 7, title: "T", url: "", author: "ada", headRefName: "b", isDraft: false, state: "OPEN",
        checks: .init(failed: failed))
    pr.mergeState = failed > 0 ? "UNSTABLE" : "CLEAN"
    return pr
}

/// An app whose project "r" has the PR's folder "w" (on its branch "b"), with `chats` in it.
@MainActor private func app(_ chats: [Session]) -> AppModel {
    let app = AppModel(builtins: [])
    app.worktrees = [Worktree(id: "w", repoId: "r", branch: "b", path: "/tmp/kelp-pr-7")]
    app.sessions = chats
    return app
}

/// The line shows the chat that needs you most: asks, then failed, then news, then working, then the rest.
@MainActor @Test func theChatThatNeedsYouMostComesFirst() {
    let chats = [
        chat("quiet", .paused), chat("works", .working), chat("news", .done, unread: true), chat("failed", .error),
        chat("asks", .waiting)
    ]
    #expect(PRChats.pressing(chats).map(\.id) == ["asks", "failed", "news", "works", "quiet"])
}

/// Only live agents in the PR's folder count, whoever started them: not a terminal, an ended chat or another folder's.
@MainActor @Test func theChatsOnAPullRequestAreTheAgentsInItsFolder() {
    var reviewer = chat("reviewer", .working)
    reviewer.role = .reviewer
    var ended = chat("ended", .paused)
    ended.status = .exited
    let shell = Session(id: "shell", worktreeId: "w", cwd: "/", command: "zsh")
    let app = app([chat("mine", .paused), reviewer, ended, shell, chat("elsewhere", .working, in: "x")])
    #expect(PRChats.on(app.worktrees.first, app).map(\.id) == ["reviewer", "mine"])
    #expect(PRChats.on(nil, app).isEmpty)
}

/// A chat's name is in the sidebar's ink: orange when it asks, red when it failed, full ink for news, the light while
/// it works, grey at rest.
@MainActor
@Test(arguments: [
    (AgentStatus.waiting, false, "orange", false), (.error, false, "red", false), (.done, true, "ink", false),
    (.working, false, "ink", true), (.paused, false, "grey", false)
])
func aChatsNameIsInTheSidebarsInk(status: AgentStatus, unread: Bool, ink: String, lit: Bool) throws {
    let colors = ["orange": NSColor.textOrange, "red": .textRed, "ink": .labelColor, "grey": .secondaryLabelColor]
    let one = chat("c", status, unread: unread)
    #expect(PRChats.ink(one) === colors[ink])
    let line = try #require(PRChats.view([one], app([one]), size: TextSize.caption))
    let name = try #require(views(line).compactMap { $0 as? LitLabel }.first)
    #expect(name.working == lit)
    #expect(views(line).contains { ($0 as? AgentFace)?.mark.status == one.cornerStatus })
}

/// "+n" counts the other chats on the PR.
@MainActor @Test(arguments: [(1, nil), (3, "+2")])
func theOtherChatsAreCounted(count: Int, said: String?) throws {
    let chats = (0..<count).map { chat("c\($0)", .working) }
    let line = try #require(PRChats.view(chats, app(chats), size: TextSize.caption))
    let words = views(line).compactMap { $0 as? NSTextField }.filter { !($0 is LitLabel) }.map(\.stringValue)
    #expect(words == [said].compactMap { $0 })
}

/// A row with a chat gives it a line of its own, a caption's line taller, in place of the task's words at the end of
/// the line under the title; without one, the task's words stay.
@MainActor @Test(arguments: [false, true])
func aPullRequestsChatHasALineOfItsOwn(chatting: Bool) throws {
    let one = chat("c", .working)
    let line = chatting ? PRChats.view([one], app([one]), size: TextSize.caption) : nil
    let cell = ForgeRows.pr(pull(), worktree: true, unseen: false, task: "Cache lanes", chat: line)
    let said = views(cell).compactMap { $0 as? NSTextField }.map(\.stringValue)
    #expect(said.contains { $0.contains("Cache lanes") } == !chatting)
    #expect(line.map { views(cell).contains($0) } ?? true)
    let plain = ForgeRows.height(title: "T", width: 200), taller = ForgeRows.height(title: "T", width: 200, chat: true)
    #expect(taller > plain)
}

/// While an agent is on the PR its tab's first button is that chat, in the next step's place, and a click goes to it;
/// Merge and Files stay. With no chat the next step is back.
@MainActor @Test(arguments: [true, false])
func aPullRequestsTabShowsTheChatOnIt(chatting: Bool) throws {
    let app = app(chatting ? [chat("c", .working)] : [])
    let tab = try #require(ForgeItemTab(uri: "pr:r/7", app: app))
    tab.viewer = "ada"
    tab.prView = GitHub.PRView(pr: pull(failed: 1), body: "", baseRefName: "main", files: [], comments: [])
    let buttons = views(tab.prBar()).compactMap { $0 as? TextButton }
    let first = try #require(buttons.first)
    #expect((first.toolTip == String(localized: "Go to Chat")) == chatting)
    #expect(buttons.contains { $0.attributedTitle.string.contains("Fix with Agent") } == !chatting)
    #expect(buttons.contains { $0.attributedTitle.string.hasPrefix("Merge") })
    #expect(views(first).contains { $0 is LitLabel } == chatting)
    if chatting {
        _ = first.sendAction(first.action, to: first.target)
        #expect(app.workbench.workspaceId == "w")   // the chat's group is on screen
    }
}

/// A PR with an agent on it has Go to Chat in its right-click menu.
@MainActor @Test(arguments: [true, false])
func aPullRequestsMenuGoesToItsChat(chatting: Bool) {
    let app = app(chatting ? [chat("c", .waiting)] : [])
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    let menu = NSMenu()
    panel.fillPRMenu(menu, pull(), repoId: "r")
    #expect(menu.items.contains { $0.title == String(localized: "Go to Chat") } == chatting)
}

/// A working name's light ink is taken in the look of the window it ends up in: made in a dark one and shown in a
/// light one, it was white on white.
@MainActor @Test func aWorkingNameIsLitInTheLookItIsShownIn() {
    let label = LitLabel(labelWithString: "Fix the failed check")
    label.appearance = NSAppearance(named: .darkAqua)
    label.working = true
    label.appearance = NSAppearance(named: .aqua)
    #expect(label.textColor == label.lit(.labelColor))
    #expect(label.textColor?.usingColorSpace(.sRGB)?.brightnessComponent == 0)
}

/// On the tab's bar the chat's name keeps its room; the route on the left gives way first.
@MainActor @Test func aChatOnTheBarKeepsItsName() throws {
    let app = app([chat("c", .working)])
    app.sessions[0].title = "Fix the failed check"
    app.sessions[0].titleManual = true
    let tab = try #require(ForgeItemTab(uri: "pr:r/7", app: app))
    tab.prView = GitHub.PRView(pr: pull(failed: 1), body: "", baseRefName: "main", files: [], comments: [])
    let bar = tab.prBar()
    bar.frame = NSRect(x: 0, y: 0, width: 520, height: 32)
    bar.layoutSubtreeIfNeeded()
    let name = try #require(views(bar).compactMap { $0 as? LitLabel }.first)
    #expect(name.frame.width >= name.intrinsicContentSize.width - 1)
}
