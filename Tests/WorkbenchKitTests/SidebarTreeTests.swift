import Core
import Foundation
import Testing
import WorkbenchKit

private let r1 = Repo(id: "r1", name: "alpha", path: "/a"), r2 = Repo(id: "r2", name: "beta", path: "/b")
private func wt(_ id: String, _ repo: String, _ branch: String, archived: Bool = false) -> Worktree {
    Worktree(id: id, repoId: repo, branch: branch, path: "/\(id)", archived: archived)
}
private func agent(
    _ id: String, in w: String, _ status: AgentStatus, title: String = "", unread: Bool = false,
    agent: String = "claude"
) -> Session {
    var s = Session(id: id, worktreeId: w, cwd: "/", command: agent, agent: agent, status: status, title: title)
    s.unread = unread
    return s
}
private func tree(_ ws: [Worktree], _ ss: [Session] = []) -> SidebarTree {
    SidebarTree(projects: [r1, r2], workspaces: ws, sessions: ss)
}
private func kinds(_ items: [SidebarItem]) -> [SidebarItem.Kind] { items.map(\.kind) }

@Test func projectsListTheirWorkspacesAndLiveAgentsOnly() {
    let ss = [
        agent("a1", in: "w1", .working), agent("a2", in: "w1", .exited), agent("sh", in: "w1", .idle, agent: "shell")
    ]
    let out = tree([wt("w1", "r1", "main"), wt("w2", "r1", "old"), wt("w3", "r1", "gone", archived: true)], ss).build()
    #expect(kinds(out) == [.project("r1"), .project("r2")])
    #expect(kinds(out[0].children) == [.agent("a1"), .workspace("w2")])   // archived workspaces aren't listed
    #expect(out[0].children[0].children.isEmpty)   // an ended agent and a plain terminal aren't
}

@Test func agentsFirstLiftsProjectsWithAgentsAndKeepsTheRestInOrder() {
    let r3 = Repo(id: "r3", name: "gamma", path: "/c")
    var t = SidebarTree(
        projects: [r1, r2, r3], workspaces: [wt("w1", "r1", "main"), wt("w2", "r2", "main"), wt("w3", "r3", "main")],
        sessions: [agent("a3", in: "w3", .working)])
    #expect(kinds(t.build()) == [.project("r1"), .project("r2"), .project("r3")])   // as arranged, by default
    t.activeFirst = true
    #expect(kinds(t.build()) == [.project("r3"), .project("r1"), .project("r2")])
}

/// No Project (chats outside any project) stays the last row, whatever order the rest are in.
@Test func thePinnedProjectStaysLast() {
    let r3 = Repo(id: "r3", name: "gamma", path: "/c")
    var t = SidebarTree(
        projects: [r1, r2, r3], workspaces: [wt("w1", "r1", "main"), wt("w2", "r2", "main"), wt("w3", "r3", "main")],
        sessions: [agent("a3", in: "w3", .working)])
    t.pinnedLast = "r3"
    #expect(kinds(t.build()) == [.project("r1"), .project("r2"), .project("r3")])
    t.activeFirst = true   // r3 has the agent, yet stays last
    #expect(kinds(t.build()) == [.project("r1"), .project("r2"), .project("r3")])
    t.pinnedLast = "r1"
    #expect(kinds(t.build()) == [.project("r3"), .project("r2"), .project("r1")])
}

private func workspace(_ id: String, _ r: Repo, at t: TimeInterval = 0) -> Worktree {
    Worktree(id: id, repoId: r.id, branch: "main", path: r.path, createdAt: Date(timeIntervalSince1970: t))
}

/// A project with one screen lists its chats right under its name. Once it has another screen, its own screen gets a
/// row too, so every chat sits under the screen it is on; a screen with one chat is that chat's row.
@Test func aProjectsOwnScreenGetsARowOnceThereAreOthers() {
    let chats = [agent("a1", in: "d", .working), agent("a2", in: "d", .idle)]
    let alone = tree([workspace("d", r1)], chats).build()
    #expect(alone[0].workspace == "d" && kinds(alone[0].children) == [.agent("a1"), .agent("a2")])
    #expect(alone[1].workspace == nil && alone[1].children.isEmpty)   // no workspace at all
    let grouped = tree(
        [workspace("d", r1), workspace("g", r1, at: 1), workspace("e", r1, at: 2)],
        chats + [agent("a3", in: "g", .working)]
    ).build()
    #expect(grouped[0].workspace == "d")   // the project's row still opens its own screen
    #expect(kinds(grouped[0].children) == [.workspace("d"), .agent("a3"), .workspace("e")])
    #expect(kinds(grouped[0].children[0].children) == [.agent("a1"), .agent("a2")])
}

/// A screen with a single chat is that chat's row, which stands for the screen; the project's own screen is the
/// project's row already. With none or several chats, or folded, the screen keeps its row.
@Test func aScreenWithOneChatIsTheChatsRow() {
    let screens = [workspace("d", r1), workspace("g", r1, at: 1), workspace("e", r1, at: 2)]
    let one = [agent("a1", in: "d", .working), agent("a2", in: "g", .idle)]
    var t = tree(screens, one)
    let rows = t.build()[0].children
    #expect(kinds(rows) == [.agent("a1"), .agent("a2"), .workspace("e")])
    #expect(rows.map(\.workspace) == [nil, "g", nil])
    #expect(
        kinds(tree(screens, one + [agent("a3", in: "g", .idle)]).build()[0].children)
            == [.agent("a1"), .workspace("g"), .workspace("e")])
    t.foldedProjects = ["r1"]
    #expect(kinds(t.build()[0].children) == [.workspace("d"), .workspace("g"), .workspace("e")])
}

/// A folded project hides its chats and keeps its screens, each with the chats it hides; a project with one screen
/// folds to its own row, which holds them all.
@Test func aFoldedProjectKeepsItsScreensAndHidesTheirChats() {
    let ss = [agent("a1", in: "d", .working), agent("a2", in: "g", .waiting), agent("b1", in: "x", .working)]
    var t = SidebarTree(
        projects: [r1, r2], workspaces: [workspace("d", r1), workspace("g", r1, at: 1), workspace("x", r2)],
        sessions: ss)
    t.foldedProjects = ["r1", "r2"]
    let out = t.build()
    #expect(kinds(out[0].children) == [.workspace("d"), .workspace("g")])
    #expect(out[0].children.map(\.hidden) == [["a1"], ["a2"]])
    #expect(out[0].children.allSatisfy(\.children.isEmpty) && out[0].hidden.isEmpty)
    #expect(out[1].children.isEmpty && out[1].hidden == ["b1"])
}

/// Which workspace is the project's own doesn't follow a dragged order, and a checkout elsewhere is never it.
@Test func aProjectsOwnScreenIsItsOldestWorkspace() {
    let older = workspace("old", r1, at: 1), newer = workspace("new", r1, at: 2), branch = wt("b", "r1", "feat")
    #expect(mainWorkspace(of: r1, among: [branch, newer, older]) == older)
    #expect(mainWorkspace(of: r1, among: [branch]) == nil)
}

@Test func inboxSkipsTheAgentOnScreenAndWaitsUntilOneHasNeededYouAWhile() {
    let t0 = Date(timeIntervalSince1970: 1000)
    var a = agent("a1", in: "w1", .done, unread: true)
    a.statusAt = t0
    var b = agent("b1", in: "w2", .waiting)
    b.statusAt = t0 - 60
    var inbox = Inbox(queue: [b, a])
    inbox.now = t0 + 2
    #expect(inbox.shown.map(\.id) == ["b1"])   // a1 is a blip so far: it may go on by itself
    #expect(inbox.settlesAt == t0 + 5)   // when to look again
    inbox.now = t0 + 5
    #expect(inbox.shown.map(\.id) == ["b1", "a1"])
    #expect(inbox.settlesAt == nil)
    inbox.viewing = ["b1"]
    #expect(inbox.shown.map(\.id) == ["a1"])   // you're looking at it already
    #expect(inbox.counted.map(\.id) == ["b1", "a1"])   // but it still asks: the count keeps it
    inbox.now = t0 + 2
    #expect(inbox.counted.map(\.id) == ["b1"])   // a blip waits its turn, on screen or not
}

/// With no project on a server there are no headings. Once one is, every machine is a section: this Mac's first, with
/// its parked chats and No Project, then each host's projects under its header where its first project stood. A folded
/// machine is its header alone; a machine with nothing to list has no header.
@Test(
    arguments: [
        ([:], [], ["r3", "r1", "r4", "r2", "parked", "r5"]),
        (["r3": "box", "r4": "pi", "r2": "box"], [], ["mac", "r1", "parked", "r5", "box", "r3", "r2", "pi", "r4"]),
        (["r3": "box", "r4": "pi", "r2": "box"], ["box"], ["mac", "r1", "parked", "r5", "box", "pi", "r4"]),
        (["r3": "box", "r4": "pi", "r2": "box"], [""], ["mac", "box", "r3", "r2", "pi", "r4"]),
        (["r3": "box", "r4": "pi", "r2": "box", "r1": "pi"], ["pi"], ["mac", "parked", "r5", "box", "r3", "r2", "pi"])
    ] as [([String: String], Set<String>, [String])])
func everyMachineIsASectionOnceAProjectIsOnAServer(hosts: [String: String], folded: Set<String>, rows: [String]) {
    let r3 = Repo(id: "r3", name: "gamma", path: "/c"), r4 = Repo(id: "r4", name: "delta", path: "/d")
    let r5 = Repo(id: "r5", name: "none", path: "/e")
    var t = SidebarTree(projects: [r3, r1, r4, r2, r5], workspaces: [], sessions: [agent("a1", in: "w1", .done)])
    t.pinnedLast = "r5"
    t.parked = ["a1"]
    t.hosts = hosts
    t.folded = folded
    #expect(t.build().map(label) == rows)
}

/// A folded machine's heading holds the chats under it, a folded project's too, for their logos.
@Test func aFoldedMachineHoldsItsChats() {
    var t = tree(
        [wt("w1", "r1", "main"), wt("w2", "r2", "main")],
        [agent("a1", in: "w1", .working), agent("a2", in: "w2", .waiting)])
    t.hosts = ["r2": "box"]
    t.folded = ["", "box"]
    t.foldedProjects = ["r1"]
    let out = t.build()
    #expect(out.map(label) == ["mac", "box"])
    #expect(out.map(\.hidden) == [["a1"], ["a2"]])
}

/// A root row's name in the tests' tables: a project's id, a host, "mac" for this Mac's heading.
private func label(_ item: SidebarItem) -> String {
    switch item.kind {
    case .project(let id): id
    case .host(let host): host.isEmpty ? "mac" : host
    case .older: "older"
    case .parked: "parked"
    default: "?"
    }
}

/// A parked agent leaves its project for the "Parked" heading, which sits over the pinned row; none parked, no heading.
@Test func parkedAgentsSitUnderTheirHeadingOverThePinnedRow() {
    var t = tree(
        [wt("w1", "r1", "main"), wt("w2", "r2", "main")],
        [agent("a1", in: "w1", .working), agent("a2", in: "w1", .done)])
    t.pinnedLast = "r2"
    #expect(!kinds(t.build()).contains(.parked))
    t.parked = ["a2"]
    let out = t.build()
    #expect(kinds(out) == [.project("r1"), .parked, .project("r2")])
    #expect(kinds(out[0].children) == [.agent("a1")])
    #expect(kinds(out[1].children) == [.agent("a2")])
}

/// A group a chat made (a branch for its helpers) stands right under that chat, its own chats under it. The first one
/// on a folder of its own with no chats and no tabs is the chat's own branch, a mark on its row; one in the project's
/// folder, a second such branch, or one with tabs open keeps its row. One made from inside a group, or whose maker is
/// gone, is a screen of the project's, so the project's own screen gets its row.
@Test func aGroupAnAgentMadeStandsUnderItsChatOrMarksIt() {
    var made = wt("w2", "r1", "helper"), typed = wt("w3", "r1", "typed"), orphan = wt("w4", "r1", "orphan")
    var deep = wt("w5", "r1", "deep"), second = wt("w7", "r1", "second"), tabbed = wt("w8", "r1", "tabbed")
    var same = Worktree(id: "w6", repoId: "r1", branch: "main", path: "/a", createdAt: Date(timeIntervalSinceNow: 60))
    made.madeBy = "a1"
    typed.madeBy = "typed:a2"
    orphan.madeBy = "gone"
    deep.madeBy = "kid"   // a chat on a group's screen: a group can't hold a group
    same.madeBy = "a2"
    second.madeBy = "a2"
    tabbed.madeBy = "a1"
    let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: "/a")
    let ss = [
        agent("a1", in: "w1", .working), agent("a2", in: "w1", .idle), agent("kid", in: "w2", .working)
    ]
    var built = tree([own, made, typed, orphan, deep, same, second, tabbed], ss)
    built.withTabs = ["w8"]
    let rows = built.build()[0].children
    #expect(kinds(rows) == [.workspace("w1"), .workspace("w4"), .workspace("w5")])
    let chats = rows[0].children
    #expect(
        kinds(chats) == [
            .agent("a1"), .workspace("w2"), .workspace("w8"), .agent("a2"), .workspace("w6"), .workspace("w7")
        ])
    #expect(chats.map(\.under) == [nil, "a1", "a1", nil, "a2", "a2"])
    #expect(chats.map(\.branch) == [nil, nil, nil, "w3", nil, nil])   // w3 holds no chat: it is a2's branch
    #expect(kinds(chats[1].children) == [.agent("kid")])
}

/// A chat working in a worktree its CLI made (`Session.branchFolder`), not one of Kelp's groups, is marked with that
/// branch, on any screen; one working in a group's folder isn't, as the group has its row.
@Test func aChatsOwnWorktreeMarksItsRow() {
    let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: "/a")
    let group = Worktree(id: "w2", repoId: "r1", branch: "feat", path: "/w2", createdAt: Date(timeIntervalSinceNow: 60))
    var a1 = agent("a1", in: "w1", .working), a2 = agent("a2", in: "w1", .idle), a3 = agent("a3", in: "w2", .idle)
    a1.branchFolder = "/a/.claude/worktrees/fix"
    a2.branchFolder = "/w2"
    a3.branchFolder = "/a/.claude/worktrees/other"
    let rows = tree([own, group], [a1, a2, a3]).build()[0].children
    #expect(rows[0].children.map(\.branch) == ["session:a1", nil])
    #expect(rows[1].kind == .agent("a3") && rows[1].branch == "session:a3")
}

/// A screen's open files follow its chats, folded under one row; a screen with none has no such row, and a folded
/// project hides them with its chats.
@Test(arguments: [
    // one screen: its files under the project's own row
    (
        screens: ["d"], files: ["d": ["file:///a/x.swift", "file:///a/y.md"]], folded: false,
        rows: ["p:r1", "a:a1", "o:d", "f:d|file:///a/x.swift", "f:d|file:///a/y.md"]
    ),
    (screens: ["d"], files: [:], folded: false, rows: ["p:r1", "a:a1"]),
    (screens: ["d"], files: ["d": ["file:///a/x.swift"]], folded: true, rows: ["p:r1"]),
    // two screens: the one with files and no chat has its row over them
    (
        screens: ["d", "g"], files: ["g": ["file:///a/z.py"]], folded: false,
        rows: ["p:r1", "a:a1", "w:g", "o:g", "f:g|file:///a/z.py"]
    )
])
func aScreensOpenFilesFollowItsChats(screens: [String], files: [String: [String]], folded: Bool, rows: [String]) {
    var t = tree(screens.enumerated().map { workspace($1, r1, at: Double($0)) }, [agent("a1", in: "d", .working)])
    t.openFiles = files
    if folded { t.foldedProjects = ["r1"] }
    func keys(_ item: SidebarItem) -> [String] {
        let key =
            switch item.kind {
            case .project(let id): "p:" + id
            case .workspace(let id): "w:" + id
            case .agent(let id): "a:" + id
            case .files(let id): "o:" + id
            case .file(let id, let uri): "f:" + id + "|" + uri
            default: "?"
            }
        return [key] + item.children.flatMap(keys)
    }
    #expect(keys(t.build()[0]) == rows)
}

/// A screen's open pages fold under a row of their own, after its files, and a folded project hides them.
@Test(arguments: [(false, ["a:a1", "o:d", "f:d|file:///x", "b:d", "t:d|1", "t:d|2"]), (true, [])])
func aScreensOpenPagesFollowItsFiles(folded: Bool, rows: [String]) {
    var t = tree([workspace("d", r1, at: 0)], [agent("a1", in: "d", .working)])
    t.openFiles = ["d": ["file:///x"]]
    t.openPages = ["d": ["1", "2"]]
    if folded { t.foldedProjects = ["r1"] }
    func keys(_ item: SidebarItem) -> [String] {
        let key =
            switch item.kind {
            case .agent(let id): "a:" + id
            case .files(let id): "o:" + id
            case .file(let id, let uri): "f:" + id + "|" + uri
            case .pages(let id): "b:" + id
            case .page(let id, let tab): "t:" + id + "|" + tab
            default: "?"
            }
        return [key] + item.children.flatMap(keys)
    }
    #expect(t.build()[0].children.flatMap(keys) == rows)
}

/// With Recent, a project of this Mac with nothing in it that wasn't opened lately folds into the "older" row, after
/// this Mac's others and before No Project; open, that row lists them after it. A busy project, a server's, No Project and a
/// recent one keep their rows. nil (All) lists every project.
@Test(
    arguments: [
        (nil, false, ["mac", "r1", "r2", "r3", "r5", "box", "r4"], [String]()),
        (["r2"], false, ["mac", "r1", "r2", "older", "r5", "box", "r4"], ["r3"]),
        (["r2"], true, ["mac", "r1", "r2", "older", "r3", "r5", "box", "r4"], ["r3"]),
        ([], false, ["mac", "r1", "older", "r5", "box", "r4"], ["r2", "r3"])
    ] as [(Set<String>?, Bool, [String], [String])])
func recentFoldsTheQuietProjectsNotOpenedLately(recent: Set<String>?, open: Bool, rows: [String], folded: [String]) {
    let repos = ["r1", "r2", "r3", "r4", "r5"].map { Repo(id: $0, name: $0, path: "/" + $0) }
    var t = SidebarTree(projects: repos, workspaces: [], sessions: [agent("a1", in: "r1", .working)])
    t.workspaces = repos.map { Worktree(id: $0.id, repoId: $0.id, branch: "main", path: $0.path) }
    t.pinnedLast = "r5"
    t.hosts = ["r4": "box"]
    t.recent = recent
    t.olderOpen = open
    let out = t.build()
    #expect(out.map(label) == rows)
    #expect((out.first { $0.kind == .older }?.older ?? []) == folded)
}
