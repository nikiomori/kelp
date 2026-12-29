import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinIssues
@testable import KelpApp
@testable import KelpKit

// The agents on a pull request: the chats in its folder, on a line of their own in the PR's row and as the first
// button of its tab, in the sidebar's ink. And how the list's rows follow them, the project's tasks and its groups.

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

// MARK: the list follows its project

/// The panel in a window that is never shown, with the open pull requests `pulls` of project "r" read and laid out.
@MainActor private func panel(
    _ app: AppModel, _ pulls: [GitHub.PullRequest], joint: JointMerge? = nil
) async throws -> (panel: TasksViewController, window: PointedWindow) {
    _ = testHome
    app.land(PRsEvent(repo: "r", prs: pulls, joint: joint))
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    panel.show(worktree: "w")
    let window = PointedWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView?.addSubview(panel.view)
    panel.view.frame = window.contentView?.bounds ?? .zero
    try #require(try await waitFor { panel.table.numberOfRows >= pulls.count })
    await mainActorTurns()
    window.layoutIfNeeded()
    return (panel, window)
}

/// Project "r" has these tasks, on one page.
@MainActor private func land(_ tasks: [TaskLine], in app: AppModel) {
    app.latest(TasksEvent.self).byKey["r"] = TasksEvent(
        repo: "r", pages: [TaskPage(path: "/tmp/kelp-pr/doc.md", slug: "tasks", title: "Tasks", tasks: tasks)])
}

/// Pull request `number`, on a branch of its own. It goes into another branch than the project's, so it isn't listed
/// under Merge All.
private func pull(_ number: Int) -> GitHub.PullRequest {
    var pr = pull()
    (pr.number, pr.headRefName, pr.baseRefName) = (number, "b\(number)", "next")
    return pr
}

/// What a row says and shows: its words with their ink, its tips, its marks and what VoiceOver reads. AppKit's own
/// parts of a label or a picture (`NSTextFieldSimpleLabel`) are left out: they come once it is laid out.
@MainActor private func read(_ row: NSView?) -> [String] {
    (row.map(views) ?? []).filter { !"\(type(of: $0))".contains("Simple") }.map { view in
        let own =
            switch view {
            case let name as LitLabel: "\(name.stringValue) \(name.ink) \(name.working)"
            case let words as NSTextField: "\(words.stringValue) \(words.textColor ?? .clear)"
            case let mark as StatusMark: "\(mark.status?.rawValue ?? "") \(mark.limited)"
            default: ""
            }
        return "\(type(of: view)) \(own) \(view.toolTip ?? "") \(view.accessibilityLabel() ?? "")"
    }
}

private func limited(_ id: String) -> Session {
    var chat = chat(id, .done)
    chat.limitHit = LimitHit(kind: "weekly", resets: nil)
    return chat
}

/// What can happen to what a row shows of its project, and the row that says it: a chat works on pull request 7 and on
/// issue 3's task; the chat of 8's task has ended.
private let news: [(String, Int, @MainActor (AppModel) -> Void)] = [
    ("its chat asks", 7, { $0.sessions[0].status = .waiting }),
    ("its chat is done", 7, { $0.sessions[0] = chat("c", .done, unread: true) }),
    ("its chat has another name", 7, { $0.sessions[0].title = "Renamed" }),
    ("its chat got further", 7, { $0.sessions[0].progress = 40 }),   // VoiceOver says how far
    ("a plan's limit stopped its chat", 7, { $0.sessions[0] = limited("c") }),
    ("a second chat came", 7, { $0.sessions.append(chat("second", .working)) }),
    ("its chat went", 7, { $0.sessions.removeFirst() }),
    ("its chat went to another group", 7, { $0.sessions[0].worktreeId = "x" }),
    ("its group is on another branch", 7, { $0.worktrees[0].branch = "z" }),
    ("its group was put away", 7, { $0.worktrees[0].archived = true }),
    ("a chat came", 8, { $0.sessions.append(chat("new", .working, in: "x")) }),
    ("its task has other words", 8, { $0.latest(TasksEvent.self).byKey["r"]?.pages[0].tasks[0].text = "Lanes" }),
    ("its task's chat went to another group", 8, { $0.sessions[1].worktreeId = "w" }),
    ("its task's group is on another branch", 8, { $0.worktrees[1].branch = "z" }),
    ("its task's chat asks", 3, { $0.sessions[0].status = .waiting }),
    ("its task is only proposed", 3, { $0.latest(TasksEvent.self).byKey["r"]?.pages[0].tasks[1].proposed = true }),
    ("its task went", 3, { $0.latest(TasksEvent.self).byKey["r"]?.pages[0].tasks.removeLast() }),
    ("a group is on it", 3, { $0.worktrees[1].issue = "#3" })
]

/// Whatever a row shows of its project reaches it by itself, and the row then reads as one drawn anew, at its height.
@MainActor @Test(arguments: news)
func aRowSaysWhatHappensInItsProject(_ what: String, number: Int, happens: @MainActor (AppModel) -> Void) async throws {
    let app = app([chat("c", .working), chat("ended", .exited, in: "x")])
    app.worktrees.append(Worktree(id: "x", repoId: "r", branch: "b8", path: "/tmp/kelp-pr-8"))
    land(
        [
            TaskLine(id: "a", text: "Cache lanes", line: 4, chats: ["ended"]),
            TaskLine(id: "b", text: "Fix the icon", line: 5, chats: ["c"], issue: "i/3")
        ], in: app)
    let (panel, window) = try await panel(app, [pull(), pull(8)]), table = panel.table
    defer { withExtendedLifetime(window) {} }
    let issue = GitHub.Issue(number: 3, title: "T", body: "", url: "i/3", labels: [], assignees: [], state: "OPEN")
    let rows: [TasksViewController.Row] = [.pr(pull()), .pr(pull(8)), .issue(issue)]
    panel.show(rows, of: .pulls, filter: panel.filter.indexOfSelectedItem, picked: nil)
    window.layoutIfNeeded()
    let row = try #require(rows.firstIndex { TasksViewController.number($0) == number })
    func cell() -> NSView? { table.view(atColumn: 0, row: row, makeIfNecessary: true) }
    let drawn = cell(), before = read(drawn)
    #expect(cell() === drawn)   // it stays the row's until it's drawn again
    happens(app)
    #expect(try await waitFor { read(cell()) != before })
    #expect(read(cell()) == read(panel.tableView(table, viewFor: nil, row: row)))
    #expect(table.rect(ofRow: row).height == panel.tableView(table, heightOfRow: row))
}

/// A chat that comes to a pull request out of sight makes its row taller, so the list ends where it will; its going
/// makes it as tall as before.
@MainActor @Test func aRowOutOfSightIsAsTallAsItsLines() async throws {
    let app = app([]), pulls = (1...30).map(pull(_:))
    app.worktrees[0].branch = "b30"
    let (panel, window) = try await panel(app, pulls), table = panel.table
    defer { withExtendedLifetime(window) {} }
    let end = table.rect(ofRow: 29).maxY
    #expect(table.visibleRect.maxY < end)
    app.sessions = [chat("c", .working)]
    #expect(try await waitFor { table.rect(ofRow: 29).maxY > end })
    app.sessions = []
    #expect(try await waitFor { table.rect(ofRow: 29).maxY == end })
}

/// The note under a pull request left out of a joint one follows its agents: with one it says who gets it, and is
/// longer.
@MainActor @Test func aPartsNoteFollowsItsAgents() async throws {
    let app = app([])
    let joint = JointMerge(
        repoId: "r", number: 9, head: "", taken: [.init(number: 8, title: "T", branch: "b8")],
        leftOut: [.init(number: 7, title: "T", branch: "b")], checks: [])
    let (panel, window) = try await panel(app, [pull(), pull(8), pull(9)], joint: joint), table = panel.table
    defer { withExtendedLifetime(window) {} }
    let part = table.numberOfRows - 1
    func note() -> [String] { read(table.view(atColumn: 0, row: part, makeIfNecessary: true)) }
    let alone = note(), height = table.rect(ofRow: part).height
    app.sessions = [chat("c", .working)]
    #expect(try await waitFor { note() != alone })
    #expect(table.rect(ofRow: part).height > height)
    app.sessions = []
    #expect(try await waitFor { note() == alone })
    #expect(table.rect(ofRow: part).height == height)
}

/// News of a task's chat on the pull request under the pointer leaves Merge… there, the row chosen and the list where
/// it stood: the whole list was read into the table again, which let go of both.
@MainActor @Test func aChatsNewsLeavesTheRestOfTheListAsItWas() async throws {
    let app = app([chat("c", .working)]), pulls = (1...30).map(pull(_:))
    app.worktrees[0].branch = "b20"
    land([TaskLine(id: "a", text: "Cache lanes", line: 4, chats: ["c"])], in: app)
    let (panel, window) = try await panel(app, pulls), table = panel.table, row = 19
    defer { withExtendedLifetime(window) {} }
    table.scroll(table.rect(ofRow: row - 2).origin)
    window.layoutIfNeeded()
    panel.lastOpened = ForgeItemTab.uri(.pr, repoId: "r", number: 20)   // so choosing it opens no tab here
    table.selectRowIndexes([row], byExtendingSelection: false)
    let place = table.rect(ofRow: row), stood = table.visibleRect.origin
    window.pointer = table.convert(NSPoint(x: place.midX, y: place.midY), to: nil)
    let enter = try #require(
        NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
    try #require(table.rowView(atRow: row, makeIfNecessary: true)).mouseEntered(with: enter)
    func cell() -> ForgeRowCell? { table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ForgeRowCell }
    let drawn = cell()
    #expect(drawn?.mergeButton?.isHidden == false)
    app.sessions[0].status = .waiting
    #expect(try await waitFor { cell() !== drawn })
    #expect(cell()?.mergeButton?.isHidden == false)
    #expect(table.selectedRow == row && table.visibleRect.origin == stood)
}

private func group(_ branch: String, path: String = "/w", of repo: String = "r", archived: Bool = false) -> Worktree {
    Worktree(repoId: repo, branch: branch, path: path, archived: archived)
}

/// The list looks a pull request's folder up by its branches and finds the one its tab and its menu do: the project's
/// first open group on its branch or on `pr-<n>`. The project's own checkout is it only off the base branch: a fork's
/// "main" isn't the project's.
@MainActor
@Test(
    arguments: [
        ("b", [group("z"), group("b")], 1), ("b", [group("pr-7"), group("b")], 0),
        ("b", [group("b"), group("pr-7")], 0), ("b", [group("b", archived: true), group("b", of: "other")], nil),
        ("b", [group("b", path: "/one")], 0), ("main", [group("main", path: "/one"), group("main")], 1)
    ] as [(String, [Worktree], Int?)])
func aPullRequestsFolderIsFoundByItsBranch(head: String, groups: [Worktree], found: Int?) {
    let app = AppModel(builtins: [])
    app.repos = [Repo(id: "r", name: "one", path: "/one")]
    app.worktrees = groups
    var pr = pull()
    pr.headRefName = head
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    panel.show(worktree: nil)
    let id = found.map { groups[$0].id }
    #expect(panel.folder(of: pr)?.id == id && PRWork(app: app, repoId: "r", pr: pr).worktree?.id == id)
}
