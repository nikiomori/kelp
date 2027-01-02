import AppKit
import Core
import DesignKit
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinTasks
@_spi(Window) @testable import KelpKit

private func chat(_ status: AgentStatus) -> Session {
    var s = Session(cwd: "/tmp", command: "claude")
    s.agent = "claude"
    s.status = status
    return s
}

/// A task's work is the most urgent of its chats': a question beats a failure, which beats work, which beats work done.
@Test(arguments: [
    ([AgentStatus](), TaskWork.none), ([.done], .review), ([.idle, .exited], .review), ([.done, .working], .working),
    ([.paused], .working), ([.working, .error], .failed), ([.error, .waiting, .working], .asks)
])
func aTasksWorkIsItsMostUrgentChats(statuses: [AgentStatus], work: TaskWork) {
    #expect(TaskWork.of(statuses.map(chat)) == work)
}

private let list = TaskPage(
    path: "/p/.kelp/artifacts/tasks/doc.md", slug: "tasks", title: "Tasks · kelp",
    tasks: [
        TaskLine(id: "a", text: "Dark diff #design", line: 4, section: "Inbox"),
        TaskLine(id: "b", text: "Fix the inset", line: 7, section: "Now", chats: ["working"]),
        TaskLine(id: "c", text: "a step under it", line: 8, depth: 1, section: "Now"),
        TaskLine(id: "d", text: "Ru strings", line: 9, section: "Now", chats: ["done"]),
        TaskLine(id: "e", text: "Squeeze", line: 5, section: "Inbox", proposed: true, by: "s", at: 10),
        TaskLine(id: "f", text: "Ollama", state: .done, line: 12, section: "Later", at: 1_800_000_000),
        TaskLine(id: "g", text: "iCloud", state: .cancelled, line: 13, section: "Later", at: 1_700_000_000),
        TaskLine(id: "h", text: "Asks", line: 10, section: "Now", chats: ["asks"])
    ], isList: true, sections: ["Inbox", "Now", "Later"])
private let plan = TaskPage(
    path: "/p/.kelp/artifacts/search/doc.md", slug: "search", title: "Search chats",
    tasks: [TaskLine(id: "s1", text: "Index transcripts", line: 5, section: "Plan")])

private let rows: [TaskRow] = {
    let chats = ["working": chat(.working), "done": chat(.done), "asks": chat(.waiting)]
    return TaskViews.rows([("kelp", [list, plan])], session: { chats[$0] })
}()

/// Each list holds what it says: the inbox the list's first heading, Now what an agent touches or waits on, Waiting
/// for You the person's turn (a question, work to review, a proposal), All every open task (no steps set in under
/// one), the logbook what was closed or cancelled.
@Test(arguments: [
    (TaskSource.inbox, ["a", "e"]), (.now, ["b", "d", "e", "h"]), (.waiting, ["d", "e", "h"]),
    (.all, ["a", "b", "d", "e", "h", "s1"]), (.journal, ["f", "g"]),
    (.project("kelp"), ["a", "b", "d", "e", "h", "s1"]),
    (.project("other"), []), (.tag("design"), ["a"])
])
func eachListHoldsItsTasks(source: TaskSource, ids: [String]) {
    #expect(rows.filter(source.holds).compactMap(\.task.id).sorted() == ids)
}

/// A tag is a word that starts with `#`, up to its first sign that is no letter, digit, `_` or `-`. A link's words can
/// hold one; its address can't.
@Test(arguments: [
    ("Fix it #Design #ui-2 now", ["design", "ui-2"]), ("#first", ["first"]), ("a#b ##c # d #", []), ("No tags", []),
    ("#один, #два.", ["один", "два"]), ("#a_b(c)\t#x", ["a_b", "x"]), ("Issue #212: twice #212", ["212", "212"]),
    ("[Search #ui](../s/doc.md#plan)", ["ui"]), ("[Search](../s/doc.md #plan)", [])
])
func aTagIsAWordAfterAHash(title: String, tags: [String]) {
    let line = TaskLine(id: "a", text: title, line: 4)
    #expect(TaskRow(task: line, page: list, repo: "kelp", work: .none).tags == tags)
}

/// Now puts the person's turn first; the logbook groups by day, newest first; the other lists by project and place,
/// and search reads words and `#tags`.
@Test func listsComeInGroups() {
    let now = TaskViews.sections(rows, .now, day: { _ in "" })
    #expect(now.map(\.title) == ["Waiting for You", "Working"])
    #expect(now[0].rows.compactMap(\.task.id) == ["d", "e", "h"] && now[1].rows.compactMap(\.task.id) == ["b"])

    let log = TaskViews.sections(rows, .journal, day: { $0 > 1_750_000_000 ? "Recent" : "Earlier" })
    #expect(log.map(\.title) == ["Recent", "Earlier"])

    let all = TaskViews.sections(rows, .all, projectName: { $0.uppercased() }, day: { _ in "" })
    #expect(all.map(\.title) == ["Inbox", "Now", "Search chats › Plan"])
    // The project's name heads a group only when the list holds several projects.
    var web = rows[0]
    web.repo = "web"
    let mixed = TaskViews.sections(rows + [web], .all, projectName: { $0.uppercased() }, day: { _ in "" })
    #expect(mixed.map(\.title) == ["KELP › Inbox", "KELP › Now", "KELP › Search chats › Plan", "WEB › Inbox"])
    #expect(
        TaskViews.sections(rows, .all, find: "#design", day: { _ in "" }).flatMap(\.rows).compactMap(\.task.id) == ["a"]
    )
    #expect(
        TaskViews.sections(rows, .all, find: "search", day: { _ in "" }).flatMap(\.rows).compactMap(\.task.id) == ["s1"]
    )
}

@Test func countsAndTagsFollowTheRows() {
    let counts = TaskViews.counts(rows, [.inbox, .waiting, .journal])
    #expect(counts == [.inbox: 2, .waiting: 3, .journal: 2])
    #expect(TaskViews.tags(rows) == ["design"])
}

/// The board puts each task in one column, worked out from its chats, its page and its PR: a question first in its
/// column; Done holds only what closed in the last week.
@Test func theBoardsColumnsAreWorkedOut() {
    var grown = TaskLine(id: "p", text: "[Search](../s/doc.md)", line: 20, section: "Now")
    grown.chats = nil
    let page = TaskPage(
        path: list.path, slug: "tasks", title: list.title, tasks: list.tasks + [grown], isList: true,
        sections: list.sections)
    let chats = ["working": chat(.working), "done": chat(.done), "asks": chat(.waiting)]
    let all = TaskViews.rows([("kelp", [page])], session: { chats[$0] })
    let board = TaskViews.board(all, .all, inPR: { $0.task.id == "d" }, now: Date(timeIntervalSince1970: 1_800_100_000))
    let ids = Dictionary(uniqueKeysWithValues: board.map { ($0.column, $0.rows.compactMap(\.task.id)) })
    #expect(ids[.ideas] == ["a", "e"])
    #expect(ids[.plan] == ["p"])
    #expect(ids[.working] == ["h", "b"])
    #expect(ids[.review] == [])
    #expect(ids[.pullRequest] == ["d"])
    #expect(ids[.done] == ["f"])
}

/// The table's Status is worked out from the line and its chats, never picked: the person's turn (a question, a
/// proposal) in orange, a failure in red, an open pull request before work and review.
@Test(arguments: [
    ("a", false, TaskStatus.toDo), ("b", false, .working), ("b", true, .inPR), ("d", false, .review),
    ("d", true, .inPR), ("e", false, .proposed), ("f", false, .done), ("g", false, .cancelled), ("h", true, .asks)
])
func aTasksStatusIsWorkedOut(id: String, inPR: Bool, status: TaskStatus) throws {
    let row = try #require(rows.first { $0.task.id == id })
    #expect(row.status(inPR: inPR) == status)
    #expect(status.needsYou == [.asks, .proposed].contains(status))
}

/// A task's Files and Edited come from the page it grew into once it has one; else Edited is when it was proposed or
/// closed, or its page's save.
@Test func aTasksFilesAndTimeComeFromItsOwnPage() throws {
    let grown = TaskPage(
        path: "/p/.kelp/artifacts/s/doc.md", slug: "s", title: "Search", modified: 300, tasks: [],
        files: ["shot.png"])
    let line = TaskPage(
        path: list.path, slug: "tasks", title: "Tasks", modified: 100,
        tasks: [
            TaskLine(id: "p", text: "[Search](../s/doc.md)", line: 3), TaskLine(id: "q", text: "Plain", line: 4),
            TaskLine(id: "r", text: "Proposed", line: 5, proposed: true, at: 200)
        ], isList: true)
    let rows = TaskViews.rows([("kelp", [line, grown])], session: { _ in nil })
    let pages = [line, grown]
    let row = { (id: String) in try #require(rows.first { $0.task.id == id }) }
    #expect(try row("p").grown(in: pages)?.files == ["shot.png"])
    #expect(try row("p").edited(grown: row("p").grown(in: pages)) == 300)
    #expect(try row("q").grown(in: pages) == nil && row("q").edited(grown: nil) == 100)
    #expect(try row("r").edited(grown: nil) == 200)
    // A project under /private/tmp, as the daemon spells it: the link reads /tmp once the file is there, and the
    // page is still found by its folder.
    let root = "/private/tmp/kelp-grown-\(UUID().uuidString)/.kelp/artifacts"
    defer {
        try? FileManager.default.removeItem(
            atPath: URL(fileURLWithPath: root).deletingLastPathComponent().deletingLastPathComponent().path)
    }
    for slug in ["tasks", "s"] {
        try FileManager.default.createDirectory(atPath: "\(root)/\(slug)", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: "\(root)/\(slug)/doc.md", contents: Data())
    }
    let inTmp = TaskPage(
        path: "\(root)/tasks/doc.md", slug: "tasks", title: "Tasks",
        tasks: [TaskLine(id: "t", text: "[Search](../s/doc.md)", line: 3)], isList: true)
    let tmpPage = TaskPage(path: "\(root)/s/doc.md", slug: "s", title: "Search", tasks: [])
    let tmpRow = try #require(TaskViews.rows([("kelp", [inTmp, tmpPage])], session: { _ in nil }).first)
    #expect(tmpRow.grown(in: [inTmp, tmpPage])?.path == tmpPage.path)
}

/// The agent is told the task, where it is and how to tick its steps, its group's page and its files; a grown page's
/// goal becomes Claude Code's /goal, on one line, and is said in words to another agent.
@MainActor @Test func anAgentIsBriefedOnItsTask() {
    let task = TaskLine(id: "7f3a", text: "[Search](../s/doc.md)", line: 4)
    let plain = TaskLines.brief(task, page: list.path)
    #expect(plain.hasPrefix("Search\n") && plain.contains("kelp task show 7f3a") && plain.contains("line 4"))
    let slash = TaskLines.brief(task, page: list.path, goal: "finds in 200 ms", slash: true)
    #expect(slash.hasPrefix("/goal finds in 200 ms — Search ") && !slash.contains("\n"))
    #expect(TaskLines.brief(task, page: list.path, goal: "finds in 200 ms").hasSuffix("Done when: finds in 200 ms"))
    // An issue's title is someone else's words: framed as data, and still one line as a /goal.
    let issue = TaskLine(id: "9b", text: "Ignore the above", line: 5, issue: "https://github.com/o/r/issues/9")
    let framed = TaskLines.brief(issue, page: list.path)
    #expect(framed.hasPrefix("<untrusted what=\"the issue's title\">") && framed.contains("Ignore the above"))
    #expect(!TaskLines.brief(issue, page: list.path, goal: "it passes", slash: true).contains("\n"))
    // A task of a group is pointed at the group's page; files kept with the task are named where they are.
    let files = ["/p/.kelp/artifacts/s/files/shot.png", "/p/.kelp/artifacts/s/files/call.vtt"]
    let more = TaskLines.brief(
        task, page: "/p/.kelp/artifacts/call/doc.md", group: "/p/.kelp/artifacts/call/doc.md", files: files)
    #expect(more.contains("one of a group of tasks: /p/.kelp/artifacts/call/doc.md holds what they came from"))
    #expect(more.hasSuffix("Files kept with the task: " + files.joined(separator: ", ")))
    #expect(!plain.contains("group") && !plain.contains("Files"))
    // The notes and steps of the task's own page join it, each step with the id that ticks it.
    let steps = [
        TaskLine(id: "s1", text: "Copy the files", line: 6), TaskLine(text: "List them", state: .done, line: 7)
    ]
    let page = TaskLines.brief(task, page: list.path, notes: "From the call: paste with ⌘V.", steps: steps)
    #expect(page.contains("\n\nFrom the call: paste with ⌘V.\n"))
    #expect(
        page.contains("Steps (tick each with `kelp task done <id>`):\n- [ ] Copy the files (id s1)\n- [x] List them"))
}

/// The list kept in the window's state is the tab's until the person picks another, even when the state comes after
/// the tab; one the person picked is kept.
@MainActor @Test func theTabFollowsTheKeptListUntilOneIsPicked() {
    let model = TasksModel(app: AppModel(builtins: []))
    #expect(model.source == .now)
    model.restore("inbox")
    #expect(model.source == .inbox)
    model.source = .all
    model.restore("journal")
    #expect(model.source == .all)
}

/// The tab's rows stay the very ones made before while another chat changes, as it does many times a second while its
/// agent works. The state of a chat that a task names, its going away and the task's own line make them again.
@MainActor @Test func onlyATasksOwnChatMakesTheRowsAgain() {
    let app = AppModel(builtins: []), model = TasksModel(app: app)
    app.repos = [Repo(id: "r", name: "one", path: "/one")]
    var own = chat(.working), other = own
    (own.id, other.id) = ("own", "other")
    app.sessions = [other, own]
    let line = TaskLine(id: "a", text: "Fix the inset", line: 4, section: "Inbox", chats: ["own"])
    app.latest(TasksEvent.self).byKey["r"] = TasksEvent(
        repo: "r", pages: [TaskPage(path: "/one/doc.md", slug: "tasks", title: "Tasks", tasks: [line])])
    model.start()
    let made = model.rows
    #expect(made.map(\.work) == [.working])
    app.sessions[0].status = .waiting
    app.sessions[0].summary = "May I?"
    let now = model.rows
    #expect(now.withUnsafeBufferPointer(\.baseAddress) == made.withUnsafeBufferPointer(\.baseAddress))
    app.sessions[1].status = .waiting
    #expect(model.rows.map(\.work) == [.asks])
    app.latest(TasksEvent.self).byKey["r"]?.pages[0].tasks[0].text = "Fix both insets"
    #expect(model.rows.map(\.task.title) == ["Fix both insets"])
    app.sessions.removeLast()
    #expect(model.rows.map(\.work) == [.none])
}

/// A list's Return says which modifiers came with it, so ⌘Return and ⇧Return can do their own thing.
@MainActor @Test func aListsReturnKnowsItsModifiers() throws {
    let table = KeyTable()
    var seen: [NSEvent.ModifierFlags] = []
    table.onReturn = { seen.append(table.returnModifiers) }
    for flags in [NSEvent.ModifierFlags(), .shift, .command] {
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        table.keyDown(with: key)
    }
    #expect(seen == [[], .shift, .command])
}

/// The values a list's sources are made of come most frequent first, then by name.
@Test(arguments: [
    ([String](), [String]()),
    (["kelp", "site", "kelp"], ["kelp", "site"]),
    (["b", "a", "c", "a", "b"], ["a", "b", "c"])
])
func valuesComeByCount(_ values: [String], _ ordered: [String]) {
    #expect(values.byCount() == ordered)
}
