import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// What a message names besides files and chats: symbols and problems after "@", issues and pull requests after "#".

private func symbol(_ name: String, _ line: Int, _ path: String = "/r/Sources/Queue.swift") -> CodeSymbol {
    CodeSymbol(name: name, kind: "func", line: line, path: path)
}
private func rows(_ symbols: [CodeSymbol], to agent: String = "claude") -> [ChatPick.Row] {
    symbols.compactMap { ChatPick.row($0, in: "/r", to: agent) }
}
private func issue(_ number: Int, _ title: String, by author: String? = nil) -> GitHub.Issue {
    var made = GitHub.Issue(
        number: number, title: title, body: "It stalls.", url: "https://x/\(number)", labels: [], assignees: [],
        state: "OPEN")
    made.author = author
    return made
}
private func pull(
    _ number: Int, _ title: String, by author: String = "sam", draft: Bool = false,
    _ checks: GitHub.PullRequest.Checks = .init()
) -> GitHub.PullRequest {
    GitHub.PullRequest(
        number: number, title: title, url: "https://x/\(number)", author: author, headRefName: "b", isDraft: draft,
        state: "OPEN", checks: checks)
}

@Test(arguments: [
    ("claude", "enqueue() in @Sources/Queue.swift:48 "), ("codex", "enqueue() in Sources/Queue.swift:48 ")
])
func aSymbolGoesAsItsNameFileAndLine(agent: String, insert: String) {
    let row = rows([symbol("enqueue()", 48)], to: agent).first
    #expect(row?.insert == insert && row?.title == "enqueue()" && row?.note == "Queue.swift:48")
    #expect(rows([symbol("far()", 1, "/other/a.swift")]).isEmpty)
}

/// Three at most, the best first, each once, between the files and the chats; ↩ takes one when nothing stands above.
@Test func symbolsStandUnderTheFiles() {
    let symbols = rows([
        symbol("dequeueNext()", 71), symbol("enqueue()", 48), symbol("enqueue()", 48), symbol("enqueueAll()", 60),
        symbol("reenqueue()", 80), symbol("other()", 1)
    ])
    let file = ChatPick.Row(title: "Enq.swift", note: "", insert: "@Enq.swift ", section: .files)
    let chat = ChatPick.Row(title: "enq", note: "", insert: "enq ", section: .chats)
    let shown = ChatPick.mentions(files: [file], symbols: symbols, chats: [chat], project: [], "enq")
    #expect(shown.map(\.section) == [.files, .symbols, .symbols, .symbols, .chats])
    #expect(shown[1].title == "enqueue()" && Set(shown.map(\.id)).count == shown.count)
    let alone = ChatPick.mentions(files: [], symbols: symbols, chats: [], project: [], "other")
    #expect(alone.map(\.title) == ["other()"])
}

@Test(arguments: [
    ([true, true, false, false], "2 errors, 2 warnings in open files"), ([true, true], "2 errors in open files"),
    ([false, false], "2 warnings in open files")
])
func theProblemsAreCounted(problems: [Bool], words: String) { #expect(ChatPick.count(problems) == words) }

/// The problems are those of this workspace's open files, and there is no row without one.
@MainActor @Test func problemsGoAsLinesAfterTheMessage() async throws {
    let app = AppModel(builtins: [])
    app.worktrees = [
        Worktree(id: "w", repoId: "r", branch: "main", path: "/r"),
        Worktree(id: "v", repoId: "r", branch: "b", path: "/r/.trees/v")
    ]
    app.sessions = [Session(id: "me", worktreeId: "w", cwd: "/r", command: "x", agent: "codex", title: "Me")]
    let model = ChatModel(id: "me", app: app)
    func open(_ path: String, _ problems: [CodeProblem]?) {
        app.latest(FileEvent.self).byKey[path] = FileEvent(path: path, stamp: nil, problems: problems)
    }
    func problem(_ line: Int, _ isError: Bool, _ message: String) -> CodeProblem {
        CodeProblem(line: line, column: 0, endLine: line, endColumn: 1, isError: isError, message: message)
    }
    open("/r/a.swift", nil)
    open("/r/.trees/v/a.swift", [problem(0, true, "another workspace's")])
    #expect(model.projectToMention().isEmpty)

    open("/r/a.swift", [problem(1, false, "unused"), problem(3, true, "too"), problem(8, true, "no such name")])
    let row = try #require(model.projectToMention().first)
    #expect(row.title == "Problems" && row.note.hasPrefix("2 errors, "))
    model.draft.text = "Fix the @Problems"
    model.mentioned(row)
    model.keepDraft()
    #expect(ChatDraft.kept("me", in: app) == model.draft)
    let sent = await model.written(model.draft)
    #expect(
        sent?.contains(
            "@Problems\n````\na.swift:4: error: too\na.swift:9: error: no such name\na.swift:2: warning: unused\n````")
            == true)
}

private let issues = [
    issue(212, "Uploads stop after a failure", by: "ada"), issue(21, "Show the diff"), issue(3, "Icons")
]
private let pulls = [
    pull(215, "Free the slot", by: "me", .init(passed: 3)), pull(209, "Quieter uploads", draft: true),
    pull(4, "Red", .init(passed: 1, failed: 1)), pull(5, "Slow", .init(pending: 1)), pull(6, "Bare")
]

/// A number, or the start of a word of the title; a colour or a heading opens nothing.
@Test(arguments: [
    ("upl", ["#212", "#209"]), ("21", ["#21", "#212", "#215"]), ("FAIL", ["#212"]), ("iff", []), ("fff", []),
    ("#", []), ("", ["#212", "#21", "#3", "#215", "#209", "#4", "#5", "#6"])
])
func whatTheListAfterHashShows(query: String, shown: [String]) {
    #expect(ChatPick.items(issues, pulls, viewer: nil, query).compactMap(\.extra?.word) == shown)
}

/// ↩ takes a number's own row alone, wherever it stands: "#2" may be one that isn't open. Words take the first row.
@Test(arguments: [("21", 1), ("212", 0), ("2", nil), ("upl", 0), ("", 0)] as [(String, Int?)])
func aNumberLightsItsOwnRow(query: String, lit: Int?) {
    let rows = ChatPick.items([issue(212, "Uploads stop")], [pull(21, "Quieter uploads")], viewer: nil, query)
    #expect(ChatPick(kind: .item, query: query, range: NSRange()).lit(in: rows) == lit)
}

@Test func eachItemSaysHowItStands() {
    let rows = ChatPick.items(issues, pulls, viewer: "me", "")
    #expect(
        rows.map(\.note) == [
            "Open · ada", "Open", "Open", "Checks pass · you", "Draft · sam", "Checks fail · sam",
            "Checks running · sam",
            "Open · sam"
        ])
    #expect(rows.first?.title == "#212 Uploads stop after a failure" && rows.first?.insert == "#212 ")
    let many = (1...9).map { issue($0, "One") }
    #expect(ChatPick.items(many, [], viewer: nil, "one").count == ChatPick.fewItems)
}

/// Its title, link and description go after the message, and only for the number that is still in it.
@MainActor @Test func anIssueGoesWithItsDescription() async {
    let app = AppModel(builtins: [])
    app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/r")]
    app.sessions = [Session(id: "me", worktreeId: "w", cwd: "/r", command: "x", agent: "pi", title: "Me")]
    app.latest(IssuesEvent.self).byKey["r"] = IssuesEvent(repo: "r", issues: issues)
    app.latest(PRsEvent.self).byKey["r"] = PRsEvent(repo: "r", prs: pulls)
    let model = ChatModel(id: "me", app: app)
    for row in ChatPick.items(issues, pulls, viewer: nil, "21") { model.mentioned(row) }
    model.draft.text = "Fix #212 as in #215"
    let sent = await model.written(model.draft)
    #expect(sent?.hasPrefix("Fix #212 as in #215\n\n\(ChatExtra.heading) #212, #215\n\n") == true)
    #expect(sent?.contains("#212\n````\nUploads stop after a failure\nhttps://x/212\n\nIt stalls.\n````") == true)
    // No daemon answers here, so the pull request goes with what the list knows.
    #expect(sent?.contains("#215\n````\nFree the slot\nhttps://x/215\n\n(its description couldn't be read)") == true)
    model.keepDraft()
    #expect(ChatDraft.kept("me", in: app) == model.draft)
}
