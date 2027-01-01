import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A project and an agent's chat in a fresh store, with the project's folder on disk.
func project() throws -> (store: Store, repo: Repo, agent: Session, root: URL) {
    let store = try Store()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let repo = try store.save(Repo(name: "kelp", path: root.path))
    // The agent works on a branch of its own, in another folder: the project's list is still its to tick.
    let branch = try store.save(
        Worktree(repoId: repo.id, branch: "kelp/search", path: root.path + "-search", note: ""))
    var agent = Session(cwd: branch.path, command: "claude")
    agent.agent = "claude"
    agent.worktreeId = branch.id
    return (store, repo, try store.save(agent), root)
}

/// The person's first task makes the project's list, in the window's words, and goes under its inbox; the list is the
/// first page the project reads, and stays out of git as artifacts do.
@Test func theFirstTaskMakesTheProjectsList() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let names = TaskListNames(title: "Задачи", inbox: "Входящие")
    let made = try TaskAdd(repoId: p.repo.id, text: " Dark diff \n", names: names).handle(p.store)
    #expect(made.path.hasSuffix("/.kelp/artifacts/tasks/doc.md"))
    #expect(made.task.text == "Dark diff" && made.task.id != nil && made.task.proposed == nil)
    let text = try String(contentsOfFile: made.path, encoding: .utf8)
    #expect(text.hasPrefix("# Задачи · kelp\n\n## Входящие\n- [ ] Dark diff <!-- k:"))
    let pages = try TaskList(repoId: p.repo.id).handle(p.store)
    #expect(pages.first?.isList == true && pages.first?.title == "Задачи · kelp")
    #expect(pages.first?.tasks.map(\.text) == ["Dark diff"])
    #expect(throws: RPCError.self) { try TaskAdd(repoId: p.repo.id, text: "  ").handle(p.store) }
}

/// An agent's line is a proposal signed with its chat, and a chat proposes at most three lines a turn.
@Test func anAgentProposesAtMostThreeATurn() async throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    try Sessions.$asker.withValue(p.agent.id) {
        for n in 1...TaskAdd.proposalsPerTurn {
            let made = try TaskAdd(repoId: p.repo.id, text: "Found \(n)").handle(p.store)
            #expect(made.task.proposed == true && made.task.by == p.agent.id)
        }
        #expect(throws: RPCError.self) { try TaskAdd(repoId: p.repo.id, text: "One more").handle(p.store) }
    }
    // The person's lines are no proposals and count for nothing.
    #expect(try TaskAdd(repoId: p.repo.id, text: "Mine").handle(p.store).task.proposed == nil)
}

/// Only the person closes or cancels a task line and takes a proposal; an agent ticks the steps under a task, and
/// cancels or removes only what it proposed. A line with chats isn't removed, only cancelled.
@Test func onlyThePersonClosesATask() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let task = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    let text = try String(contentsOfFile: task.path, encoding: .utf8) + "  - [ ] index transcripts\n"
    try text.write(toFile: task.path, atomically: true, encoding: .utf8)
    let step = try #require(TaskLines.parse(text).first { $0.depth == 1 })
    let proposed = try Sessions.$asker.withValue(p.agent.id) {
        try TaskAdd(repoId: p.repo.id, text: "Flaky test").handle(p.store).task
    }
    // Through a link to its folder the list is the person's all the same.
    let artifacts = URL(fileURLWithPath: task.path).deletingLastPathComponent().deletingLastPathComponent()
    try FileManager.default.createSymbolicLink(
        atPath: artifacts.appendingPathComponent("t2").path, withDestinationPath: TaskStore.listSlug)
    let linked = artifacts.appendingPathComponent("t2/doc.md").path
    try Sessions.$asker.withValue(p.agent.id) {
        for path in [task.path, linked] {
            #expect(throws: RPCError.self, "\(path)") {
                try TaskChange(path: path, task: TaskRef(task.task), state: .done).handle(p.store)
            }
        }
        #expect(throws: RPCError.self) {
            try TaskChange(path: task.path, task: TaskRef(proposed), accept: true).handle(p.store)
        }
        #expect(throws: RPCError.self) {
            try TaskChange(path: task.path, task: TaskRef(task.task), remove: true).handle(p.store)
        }
        let ticked = try TaskChange(path: task.path, task: TaskRef(step), state: .done).handle(p.store)
        #expect(ticked?.state == .done && ticked?.at != nil)
        #expect(
            try TaskChange(path: task.path, task: TaskRef(proposed), state: .cancelled).handle(p.store)?.state
                == .cancelled)
    }
    let chatted = try TaskChange(path: task.path, task: TaskRef(task.task), chat: "s1").handle(p.store)
    #expect(chatted?.chats == ["s1"])
    #expect(throws: RPCError.self) {
        try TaskChange(path: task.path, task: TaskRef(task.task), remove: true).handle(p.store)
    }
    #expect(try TaskChange(path: task.path, task: TaskRef(task.task), state: .done).handle(p.store)?.state == .done)
    let taken = try TaskChange(path: task.path, task: TaskRef(id: proposed.id), accept: true).handle(p.store)
    #expect(taken?.proposed == nil && taken?.by == nil)
    #expect(throws: RPCError.self) {
        try TaskChange(path: p.root.appendingPathComponent("x.md").path, task: TaskRef(id: "1")).handle(p.store)
    }
}

/// What only the person does to a task, an agent is refused with what to do instead: ask the person.
@Test(arguments: ["grow", "move", "accept", "remove"])
func anAgentRefusedATaskChangeIsToldWhatToDoInstead(change: String) throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let task = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    var asked = TaskChange(path: task.path, task: TaskRef(task.task))
    switch change {
    case "grow": asked.grow = "Plan"
    case "move": (asked.move, asked.under) = (task.path, "Later")
    case "accept": asked.accept = true
    default: asked.remove = true
    }
    let said = Sessions.$asker.withValue(p.agent.id) { () -> String in
        do { _ = try asked.handle(p.store) } catch { return (error as? RPCError)?.message ?? "\(error)" }
        return "done"
    }
    #expect(said.hasSuffix(": ask the person in your chat"), "\(change): \(said)")
}

/// A chat started from an issue that already has a line joins that line instead of writing a second one.
@Test func anIssueHasOneLine() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let url = "https://github.com/o/r/issues/212"
    let first = try TaskAdd(repoId: p.repo.id, text: "Ru dates", issue: url).handle(p.store)
    let again = try TaskAdd(repoId: p.repo.id, text: "Ru dates", issue: url, chat: "s1").handle(p.store)
    #expect(again.task.id == first.task.id && again.task.chats == ["s1"])
    #expect(try TaskList(repoId: p.repo.id).handle(p.store).flatMap(\.tasks).count == 1)
}

/// An agent changes only the tasks of the project it works in.
@Test func anAgentStaysInItsProject() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let other = try project()
    defer { try? FileManager.default.removeItem(at: other.root) }
    let theirs = try TaskAdd(repoId: other.repo.id, text: "Theirs").handle(other.store)
    _ = try p.store.save(Repo(id: other.repo.id, name: "other", path: other.root.path))
    // A link in this project's pages that leads into the other's is no page of this project.
    try FileManager.default.createDirectory(
        at: p.root.appendingPathComponent(".kelp/artifacts"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
        atPath: p.root.appendingPathComponent(".kelp/artifacts/linked").path,
        withDestinationPath: URL(fileURLWithPath: theirs.path).deletingLastPathComponent().path)
    let around = p.root.appendingPathComponent(".kelp/artifacts/linked/doc.md").path
    Sessions.$asker.withValue(p.agent.id) {
        #expect(throws: RPCError.self) {
            try TaskChange(path: theirs.path, task: TaskRef(theirs.task), state: .done).handle(p.store)
        }
        #expect(throws: RPCError.self) { try TaskAdd(repoId: other.repo.id, text: "Proposed there").handle(p.store) }
        #expect(throws: RPCError.self) {
            try TaskAdd(repoId: p.repo.id, path: around, text: "Through the link").handle(p.store)
        }
    }
    #expect(try TaskList(repoId: other.repo.id).handle(other.store).flatMap(\.tasks).map(\.text) == ["Theirs"])
}

/// An agent the user typed into a Kelp terminal (`claude` in a shell) is held to the terminal's project and turns: it
/// ticks the steps there and proposes a few lines a turn, as a chat of Kelp's does.
@Test func anAgentTypedIntoATerminalWorksOnItsProjectsTasks() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    var shell = Session(cwd: p.root.path, command: "zsh")
    shell.worktreeId = try p.store.save(Worktree(repoId: p.repo.id, branch: "main", path: p.root.path, note: "")).id
    shell.statusAt = Date(timeIntervalSince1970: 1_700_000_000)
    shell = try p.store.save(shell)
    let task = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    try (String(contentsOfFile: task.path, encoding: .utf8) + "  - [ ] index transcripts\n")
        .write(toFile: task.path, atomically: true, encoding: .utf8)
    let step = try #require(try TaskList(repoId: p.repo.id).handle(p.store).first?.tasks.last)
    try Sessions.$asker.withValue("typed:" + shell.id) {
        #expect(try TaskChange(path: task.path, task: TaskRef(step), state: .done).handle(p.store)?.state == .done)
        for n in 1...TaskAdd.proposalsPerTurn {
            #expect(try TaskAdd(repoId: p.repo.id, text: "Found \(n)").handle(p.store).task.proposed == true)
        }
        // A new turn of the terminal's agent may propose again (a line keeps whole seconds).
        shell.statusAt = Date().addingTimeInterval(2)
        _ = try p.store.save(shell)
        #expect(try TaskAdd(repoId: p.repo.id, text: "Next turn").handle(p.store).task.proposed == true)
    }
}

/// Two changes to one page at once both land: each reads the page, changes a line and writes it back.
@Test func changesAtOnceKeepEachOther() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let first = try TaskAdd(repoId: p.repo.id, text: "First").handle(p.store)
    let store = p.store, repo = p.repo.id
    DispatchQueue.concurrentPerform(iterations: 40) { n in
        if n.isMultiple(of: 4) {
            _ = try? TaskChange(path: first.path, task: TaskRef(first.task), chat: "s\(n)").handle(store)
        } else {
            _ = try? TaskAdd(repoId: repo, text: "Task \(n)").handle(store)
        }
    }
    let tasks = try TaskList(repoId: p.repo.id).handle(p.store).flatMap(\.tasks)
    #expect(tasks.count == 31)
    let chats = Set(stride(from: 0, to: 40, by: 4).map { "s\($0)" })
    #expect(Set(tasks.first { $0.text == "First" }?.chats ?? []) == chats)
}

/// A task grows into a page of its own beside the list, with a heading for its plan; the line links to it, and the
/// page's own lines are tasks too. An agent may not grow one.
@Test func aTaskGrowsIntoAPage() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let made = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    Sessions.$asker.withValue(p.agent.id) {
        #expect(throws: RPCError.self) {
            try TaskChange(path: made.path, task: TaskRef(made.task), grow: "Plan").handle(p.store)
        }
    }
    let grown = try #require(
        try TaskChange(path: made.path, task: TaskRef(made.task), grow: "Plan", goalLabel: "Done when").handle(p.store))
    #expect(grown.title == "Search chats" && grown.id == made.task.id)
    let page = URL(fileURLWithPath: made.path).deletingLastPathComponent().appendingPathComponent(
        try #require(grown.page)
    )
    .standardizedFileURL
    #expect(try String(contentsOf: page, encoding: .utf8) == "# Search chats\n\n**Done when:** \n\n## Plan\n")
    try "# Search chats\n\n**Done when:** found in 200 ms\n\n## Plan\n".write(
        to: page, atomically: true, encoding: .utf8)
    let step = try TaskAdd(repoId: p.repo.id, path: page.path, text: "Index transcripts").handle(p.store)
    let pages = try TaskList(repoId: p.repo.id).handle(p.store)
    #expect(pages.first { $0.path == page.path }?.tasks.map(\.section) == ["Plan"])
    #expect(pages.first { $0.path == page.path }?.goal == "found in 200 ms")
    // The plan's steps are the agent's to tick, though they're set in no further than a task.
    try Sessions.$asker.withValue(p.agent.id) {
        let ticked = try TaskChange(path: page.path, task: TaskRef(step.task), state: .done).handle(p.store)
        #expect(ticked?.state == .done)
    }
}

/// A page grown with no heading has none, and is listed with the person's words alone.
@Test func aTasksPageOfWordsIsListed() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let made = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    let grown = try #require(
        try TaskChange(path: made.path, task: TaskRef(made.task), grow: "", goalLabel: "Done when").handle(p.store))
    let link = try #require(grown.page)
    let page = URL(fileURLWithPath: made.path).deletingLastPathComponent().appendingPathComponent(link)
        .standardizedFileURL
    #expect(try String(contentsOf: page, encoding: .utf8) == "# Search chats\n\n**Done when:** \n\n")
    let shown = { try TaskList(repoId: p.repo.id).handle(p.store).first { $0.slug != TaskStore.listSlug } }
    #expect(try shown()?.path == page.path)
    try "# Search chats\n\nFrom the call\n".write(to: page, atomically: true, encoding: .utf8)
    #expect(try shown()?.notes == "From the call")
    // A page no task links to is somebody's document, not a task's.
    _ = try Artifacts.create(.doc, title: "Report", root: p.repo.path, session: nil)
    #expect(try TaskList(repoId: p.repo.id).handle(p.store).count == 2)
}

/// A line moves to another heading or page with its id and chats; only the person moves one.
@Test func aTaskMovesWithItsChats() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let first = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    let second = try TaskAdd(repoId: p.repo.id, text: "Index transcripts", chat: "s1").handle(p.store)
    Sessions.$asker.withValue(p.agent.id) {
        #expect(throws: RPCError.self) {
            try TaskChange(path: second.path, task: TaskRef(second.task), move: second.path, under: "Later").handle(
                p.store)
        }
    }
    let later = try #require(
        try TaskChange(path: second.path, task: TaskRef(second.task), move: second.path, under: "Later").handle(p.store)
    )
    #expect(later.section == "Later" && later.chats == ["s1"])
    let grown = try #require(
        try TaskChange(path: first.path, task: TaskRef(first.task), grow: "Plan").handle(p.store))
    let page = URL(fileURLWithPath: first.path).deletingLastPathComponent().appendingPathComponent(
        try #require(grown.page)
    )
    .standardizedFileURL.path
    _ = try TaskChange(path: first.path, task: TaskRef(id: second.task.id), move: page, under: "Plan").handle(p.store)
    let pages = try TaskList(repoId: p.repo.id).handle(p.store)
    #expect(
        pages.first { $0.path == page }?.tasks.map { [$0.text, $0.section, $0.id] } == [
            ["Index transcripts", "Plan", second.task.id]
        ])
    #expect(pages.first { $0.isList == true }?.tasks.map(\.text) == ["[Search chats](../search-chats/doc.md)"])
    // A page that is gone (or no page) refuses the move, and the line stays where it was.
    let gone = URL(fileURLWithPath: page).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("gone/doc.md").path
    #expect(throws: RPCError.self) {
        try TaskChange(path: page, task: TaskRef(id: second.task.id), move: gone).handle(p.store)
    }
    let after = try TaskList(repoId: p.repo.id).handle(p.store)
    #expect(after.first { $0.path == page }?.tasks.map(\.id) == [second.task.id])
}

/// A task moved to a page with no heading goes under a new one in the words of the one who moves it (the window's
/// language; English from the CLI).
@Test(arguments: [(TaskListNames?.none, "Inbox"), (TaskListNames(title: "Задачи", inbox: "Входящие"), "Входящие")])
func aTaskMovedToAPageWithNoHeadingNamesItsInbox(names: TaskListNames?, heading: String) throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let task = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    let notes = URL(fileURLWithPath: task.path).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("notes/doc.md")
    try FileManager.default.createDirectory(at: notes.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "# Notes\n".write(to: notes, atomically: true, encoding: .utf8)
    let moved = try TaskChange(path: task.path, task: TaskRef(task.task), move: notes.path, names: names).handle(
        p.store)
    #expect(moved?.section == heading)
    #expect(try String(contentsOf: notes, encoding: .utf8).contains("## \(heading)\n- [ ] Search chats"))
}

/// A page that is a link to another (as an editor saves it, through the link) keeps its link when a task on it
/// changes: the change goes into the page it points at.
@Test(arguments: ["tick", "add", "remove", "move"])
func aLinkedPageKeepsItsLink(change: String) throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let base = p.root.appendingPathComponent(".kelp/artifacts"), fm = FileManager.default
    let real = base.appendingPathComponent("real/doc.md"), link = base.appendingPathComponent("linked/doc.md")
    try fm.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "# Plan\n\n## Steps\n- [ ] Index transcripts\n".write(to: real, atomically: true, encoding: .utf8)
    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../real/doc.md")
    let step = TaskRef(try #require(TaskLines.parse(try String(contentsOf: link, encoding: .utf8)).first))
    switch change {
    case "tick": _ = try TaskChange(path: link.path, task: step, state: .done).handle(p.store)
    case "add": _ = try TaskAdd(repoId: p.repo.id, path: link.path, text: "Search chats").handle(p.store)
    case "remove": _ = try TaskChange(path: link.path, task: step, remove: true).handle(p.store)
    default: _ = try TaskChange(path: link.path, task: step, move: link.path, under: "Later").handle(p.store)
    }
    #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == "../real/doc.md")
    let text = try String(contentsOf: real, encoding: .utf8)
    let want = [
        "tick": "- [x] Index transcripts", "add": "- [ ] Search chats", "move": "## Later\n- [ ] Index transcripts"
    ]
    #expect(want[change].map { text.contains($0) } ?? !text.contains("Index transcripts"), "\(text)")
}

/// A task moved to another heading of its own page, the page spelled another way (through /private, as the folder
/// really is), stays on it once.
@Test func aTaskMovedWithinItsPageSpelledAnotherWayStays() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let made = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    let real = Paths.realNearest(made.path)
    try #require(real != made.path)   // the temporary folder is a link (/var to /private/var)
    _ = try TaskChange(path: made.path, task: TaskRef(made.task), move: real, under: "Later").handle(p.store)
    let tasks = try TaskList(repoId: p.repo.id).handle(p.store).first { $0.isList == true }?.tasks
    #expect(tasks?.map { [$0.text, $0.section] } == [["Search chats", "Later"]])
}

/// A task's steps and notes go with it to another page or heading, set in under it as they were; removing the task
/// leaves them on the page, as tasks of their own rather than steps of the task above.
@Test(arguments: ["page", "heading", "remove"])
func aTasksStepsAreNeverLeftToTheTaskAbove(change: String) throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let base = p.root.appendingPathComponent(".kelp/artifacts")
    let from = base.appendingPathComponent("from/doc.md"), other = base.appendingPathComponent("to/doc.md")
    for file in [from, other] {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    let steps = "  - [ ] step\n    a note\n"
    try "# P\n\n## Now\n- [ ] Above\n- [ ] Search\n\(steps)- [ ] Below\n\n## Later\n".write(
        to: from, atomically: true, encoding: .utf8)
    try "# T\n\n## Plan\n- [ ] First\n".write(to: other, atomically: true, encoding: .utf8)
    let task = TaskRef(line: 5, text: "Search")
    func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
    switch change {
    case "page":
        _ = try TaskChange(path: from.path, task: task, move: other.path, under: "Plan").handle(p.store)
        #expect(try text(from) == "# P\n\n## Now\n- [ ] Above\n- [ ] Below\n\n## Later\n")
        #expect(try text(other) == "# T\n\n## Plan\n- [ ] First\n- [ ] Search\n\(steps)")
    case "heading":
        let moved = try TaskChange(path: from.path, task: task, move: from.path, under: "Later").handle(p.store)
        #expect(try text(from) == "# P\n\n## Now\n- [ ] Above\n- [ ] Below\n\n## Later\n- [ ] Search\n\(steps)")
        #expect(moved?.line == 8)
    default:
        _ = try TaskChange(path: from.path, task: task, remove: true).handle(p.store)
        #expect(
            try text(from)
                == "# P\n\n## Now\n- [ ] Above\n- [ ] step\n  a note\n- [ ] Below\n\n## Later\n")
    }
}
