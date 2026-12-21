import Foundation
import Testing

@testable import Core

/// A task line reads the same whether a person or Kelp wrote it: its box, its words, how far it is set in, and Kelp's
/// facts from the comment the page doesn't show. Any other line is no task.
@Test(arguments: [
    ("- [ ] Dark diff", TaskLine(text: "Dark diff")),
    ("* [x] Ollama", TaskLine(text: "Ollama", state: .done)),
    ("- [X] Shout", TaskLine(text: "Shout", state: .done)),
    ("- [-] iCloud limits", TaskLine(text: "iCloud limits", state: .cancelled)),
    ("    - [ ] a step", TaskLine(text: "a step", depth: 2)),
    ("1. [ ] numbered", TaskLine(text: "numbered")),
    (
        "- [ ] Squeeze <!-- k:a2d4 proposed by:s1 at:1800000000 -->",
        TaskLine(id: "a2d4", text: "Squeeze", proposed: true, by: "s1", at: 1_800_000_000)
    ),
    (
        "- [ ] Dates <!-- k:5c20 chats:s1,s2 issue:https://github.com/o/r/issues/212 -->",
        TaskLine(id: "5c20", text: "Dates", chats: ["s1", "s2"], issue: "https://github.com/o/r/issues/212")
    ),
    ("- [ ] HTML <!-- a note --> stays", TaskLine(text: "HTML <!-- a note --> stays"))
])
func aTaskLineReads(raw: String, task: TaskLine) {
    #expect(TaskLines.line(raw) == task)
}

@Test(arguments: ["- plain item", "[ ] no bullet", "# - [ ] heading", "text - [ ] inside", ""])
func otherLinesAreNoTasks(raw: String) {
    #expect(TaskLines.line(raw) == nil)
}

/// Writing a line and reading it back gives the same task; a line with no id keeps no comment.
@Test(arguments: [
    TaskLine(text: "Dark diff"),
    TaskLine(id: "7f3a", text: "Fix the inset", state: .done, at: 1_800_000_000),
    TaskLine(id: "a2d4", text: "Squeeze", depth: 1, proposed: true, by: "s1", at: 1_800_000_000, chats: ["s9"]),
    TaskLine(id: "5c20", text: "Dates", state: .cancelled, issue: "https://linear.app/t/issue/LIN-42/x")
])
func aWrittenLineReadsBack(task: TaskLine) {
    #expect(TaskLines.line(TaskLines.written(task)) == task)
}

@Test func aLineWithoutAnIdIsWrittenWithoutAComment() {
    #expect(TaskLines.written(TaskLine(text: "Plain", chats: ["s1"])) == "- [ ] Plain")
}

/// The words a task reads as and the page it grew into, out of Markdown's link.
@Test func aLinkedTaskReadsItsTitleAndPage() {
    let task = TaskLines.line("- [ ] [Search chats](../search-chats/doc.md) <!-- k:91b0 -->")
    #expect(task?.title == "Search chats")
    #expect(task?.page == "../search-chats/doc.md")
    #expect(TaskLines.line("- [ ] see [docs](https://x.dev)")?.page == nil)
}

@Test(arguments: [
    ("https://github.com/o/r/issues/212", "#212"), ("https://linear.app/t/issue/LIN-42/title", "LIN-42"),
    ("https://kelp.atlassian.net/browse/KEL-7", "KEL-7")
])
func anIssueIsNamedAsItsTrackerNamesIt(url: String, ref: String) {
    #expect(TaskLine(text: "t", issue: url).issueRef == ref)
}

private let page = """
    # Tasks · kelp

    ## Inbox
    - [ ] Dark diff

    ## Now
    - [ ] Fix the inset <!-- k:7f3a -->
      - [x] measure it
    ### notes
    - [-] iCloud
    """

/// Each line knows its heading (the page's `#` title is none) and its place.
@Test func aPagesLinesKnowTheirSections() {
    let tasks = TaskLines.parse(page)
    #expect(tasks.map(\.text) == ["Dark diff", "Fix the inset", "measure it", "iCloud"])
    #expect(tasks.map(\.section) == ["Inbox", "Now", "Now", "notes"])
    #expect(tasks.map(\.line) == [4, 7, 8, 10])
    #expect(tasks.map(\.depth) == [0, 0, 1, 0])
}

/// A lettered choice under a question is an answer, as on a review page, not a task; words that only start like one
/// are still a task.
@Test(arguments: [
    ("- [ ] B. Only the docs", false),
    ("- [x] A. Write defaults into each init(from:) *recommended*", false),
    ("- [ ] B.Only 1, 2, 4", false),
    ("- [ ] A plan for the docs", true),
    ("- [ ] B2. Second build", true),
    ("  - [ ] B. a step under a task", true)
])
func aLetteredChoiceIsNotATask(line: String, isTask: Bool) {
    #expect(TaskLines.parse("## 1. Which way\n\(line)").count == (isTask ? 1 : 0))
}

/// A new line goes last under its heading, before the blank line that ends the section; under the first heading when
/// none is named; under a new heading at the end when the named one isn't there.
@Test(arguments: [
    ("Inbox", "## Inbox\n- [ ] Dark diff\n- [ ] New <!-- k:0001 -->\n\n## Now", 5),
    (nil, "## Inbox\n- [ ] Dark diff\n- [ ] New <!-- k:0001 -->\n\n## Now", 5),
    ("Now", "  - [x] measure it\n- [ ] New <!-- k:0001 -->\n### notes", 9),
    ("Later", "- [-] iCloud\n\n## Later\n- [ ] New <!-- k:0001 -->\n", 13)
])
func aNewTaskGoesUnderItsHeading(under: String?, around: String, line: Int) {
    let (text, at) = TaskLines.add(TaskLine(id: "0001", text: "New"), under: under, to: page, newSection: "Inbox")
    #expect(text.contains(around))
    #expect(at == line)
    #expect(text.components(separatedBy: "\n")[at - 1].hasPrefix("- [ ] New"))
}

@Test func aPageWithNoHeadingGetsItsInbox() {
    let (text, at) = TaskLines.add(TaskLine(text: "First"), under: nil, to: "# Tasks · kelp\n", newSection: "Inbox")
    #expect(text == "# Tasks · kelp\n\n## Inbox\n- [ ] First\n")
    #expect(at == 4)
}

/// A line is found by its id; one without an id by its line and words, so a line that moved isn't changed instead.
@Test func aChangeFindsItsLine() throws {
    let byId = try TaskLines.change(page, TaskRef(id: "7f3a")) { $0.state = .done }
    #expect(byId.text.contains("- [x] Fix the inset <!-- k:7f3a -->"))
    #expect(byId.task.line == 7)

    let byLine = try TaskLines.change(page, TaskRef(line: 4, text: "Dark diff")) { $0.chats = ["s1"] }
    #expect(byLine.task.id != nil && byLine.task.id != "7f3a")
    #expect(TaskLines.parse(byLine.text)[0].chats == ["s1"])

    #expect(throws: TaskLines.Failure.self) { try TaskLines.change(page, TaskRef(line: 4, text: "Moved")) { _ in } }
    #expect(throws: TaskLines.Failure.self) { try TaskLines.change(page, TaskRef(id: "none")) { _ in } }
    #expect(try TaskLines.remove(page, TaskRef(id: "7f3a")).contains("Fix the inset") == false)
}

/// A grown page's goal is its **Done when:** line, in any of Kelp's languages; an empty one is none.
@Test(arguments: [
    ("# T\n\n**Done when:** ⌘P finds a chat in 200 ms\n\n## Plan\n", "⌘P finds a chat in 200 ms"),
    ("**Готово, когда:** поиск за 200 мс", "поиск за 200 мс"), ("**Done when:** \n", nil), ("**Note:** later", nil),
    ("Done when: plain text", nil)
])
func aPagesGoalIsItsDoneWhenLine(text: String, goal: String?) {
    #expect(TaskLines.goal(text) == goal)
}

/// A pasted list gives one task a line, without its bullet, number or box; a blank line gives none.
@Test(arguments: [
    (["- [ ] Fix the inset"], ["Fix the inset"]),
    (["* Dark diff", "2. Shout", "3) Squeeze"], ["Dark diff", "Shout", "Squeeze"]),
    (["• Paste lines\n\n  - [x] Done one  "], ["Paste lines", "Done one"]), (["   ", ""], []),
    (["-1 degrees"], ["-1 degrees"]), (["[ ] no bullet"], ["no bullet"])
])
func aPastedListGivesOneTaskALine(lines: [String], items: [String]) {
    #expect(TaskLines.items(lines) == items)
}

/// A page is a group by the hidden line under its title, wherever the person moves it, and only by that line.
@Test(arguments: [
    ("# Call\n<!-- k:group -->\n\n## Tasks\n", true), ("# Call\n\n  <!--k:group-->  \n", true),
    ("# Call\n\n## Tasks\n- [ ] a <!-- k:9f1c -->\n", false), ("Say <!-- k:group --> inline", false)
])
func aPageIsAGroupByItsMark(text: String, group: Bool) {
    #expect(TaskLines.isGroup(text) == group)
}

/// A page's notes are the words under its title before its first heading or task, without its goal line, its group
/// mark or Kelp's comments.
@Test(
    arguments: [
        (
            "# Call\n<!-- k:group -->\n\nAgreed: a page per task.\nLater: dates.\n\n## Tasks\n- [ ] A",
            "Agreed: a page per task.\nLater: dates."
        ),
        (
            "# Attach files\n\n**Done when:** a file is kept\n\nFrom the call: ⌘V too.\n\n## Plan\n- [ ] Copy",
            "From the call: ⌘V too."
        ),
        ("# Task\n- [ ] Step one\nnot notes", nil),
        ("# Task\n\n**Done when:** it works\n", nil),
        ("no title at all", nil)
    ] as [(String, String?)])
func aPagesNotesAreTheWordsUnderItsTitle(text: String, notes: String?) {
    #expect(TaskLines.notes(text) == notes)
}

/// What is set in under a task belongs to it, up to the next line no deeper than it: taken out with the task, it keeps
/// how far it is set in below it; when the task is removed, it stays, and its steps take the task's place.
@Test(
    arguments: [
        // Nested steps, a bullet and a note after a blank line, and the next task.
        (
            "- [ ] A\n  - [ ] b\n    - [x] c\n  - bullet\n\n  note\n\n- [ ] D", 1,
            ["  - [ ] b", "    - [x] c", "  - bullet", "", "  note"], "\n- [ ] D",
            "- [ ] b\n  - [x] c\n- bullet\n\nnote\n\n- [ ] D"
        ),
        // A step with steps of its own, moved out by its own depth.
        (
            "- [ ] A\n  - [ ] b\n    - [ ] c\n  - [ ] d", 2, ["  - [ ] c"], "- [ ] A\n  - [ ] d",
            "- [ ] A\n  - [ ] c\n  - [ ] d"
        ),
        // Tabs, and a numbered task whose steps are set in by three.
        ("- [ ] A\n\t- [ ] b\n\t\t- [ ] c", 2, ["\t- [ ] c"], "- [ ] A", "- [ ] A\n\t- [ ] c"),
        ("1. [ ] A\n   - [ ] b\n2. [ ] C", 1, ["   - [ ] b"], "2. [ ] C", "- [ ] b\n2. [ ] C"),
        // A step deeper than the note before it still leaves the task above.
        ("- [ ] A\n  note\n    - [ ] b", 1, ["  note", "    - [ ] b"], "", "note\n- [ ] b"),
        // Nothing of its own: a heading, a paragraph or a task beside it ends it.
        ("- [ ] A\n## Next\n  - [ ] b", 1, [], "## Next\n  - [ ] b", "## Next\n  - [ ] b"),
        ("- [ ] A\ntext\n  - [ ] b", 1, [], "text\n  - [ ] b", "text\n  - [ ] b")
    ] as [(String, Int, [String], String, String)])
func whatIsSetInUnderATaskBelongsToIt(text: String, line: Int, steps: [String], rest: String, removed: String) throws {
    let taken = try TaskLines.take(text, TaskRef(line: line))
    #expect(taken.steps == steps)
    #expect(taken.text == rest)
    #expect(try TaskLines.remove(text, TaskRef(line: line)) == removed)
}

/// A task's steps go right after it, before the blank line that keeps the next heading apart.
@Test(arguments: [
    ("Empty", "## Empty\n- [ ] New\n  - [ ] step\n\n## Now", 4), ("Now", "- [ ] Old\n- [ ] New\n  - [ ] step\n", 6),
    ("Later", "## Later\n- [ ] New\n  - [ ] step\n", 8)
])
func aTasksStepsGoAfterIt(under: String, around: String, line: Int) {
    let page = "# T\n\n## Empty\n## Now\n- [ ] Old\n"
    let (text, at) = TaskLines.add(
        TaskLine(text: "New"), steps: ["  - [ ] step"], under: under, to: page, newSection: "Inbox")
    #expect(text.contains(around), "\(text)")
    #expect(at == line)
}
