import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A file in `folder` holding `text`.
private func file(_ folder: URL, _ name: String, _ text: String = "x") throws -> String {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name)
    try text.write(to: url, atomically: true, encoding: .utf8)
    return url.path
}

/// The person's group is a page of its own: its title, the hidden mark, the notes, then a task a pasted line under the
/// heading, with the call's files copied beside it. The list reads it as a group with its files.
@Test func aGroupIsAPageWithItsNotesTasksAndFiles() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let downloads = p.root.appendingPathComponent("Downloads")
    let call = try file(downloads, "call.vtt", "WEBVTT")
    let made = try TaskGroup(
        repoId: p.repo.id, title: " Design call · Dec 20 ", lines: ["- [ ] Table look\n\n2. Peek on click"],
        notes: "Agreed: a page per task.\n", files: [call, try file(downloads, "board.png")], heading: "Задачи"
    ).handle(p.store)
    #expect(made.group == true && made.title == "Design call · Dec 20")
    #expect(made.tasks.map(\.title) == ["Table look", "Peek on click"])
    #expect(made.tasks.allSatisfy { $0.id != nil && $0.proposed == nil && $0.section == "Задачи" })
    #expect(made.files == ["board.png", "call.vtt"])
    let text = try String(contentsOfFile: made.path, encoding: .utf8)
    #expect(
        text.hasPrefix("# Design call · Dec 20\n<!-- k:group -->\n\nAgreed: a page per task.\n\n## Задачи\n- [ ] Table")
    )
    #expect(try String(contentsOfFile: made.filePaths[1], encoding: .utf8) == "WEBVTT")
    #expect(try TaskList(repoId: p.repo.id).handle(p.store).contains { $0.path == made.path && $0.group == true })
    // Nothing is made of a group with no name or a file that isn't there.
    for wrong in [
        TaskGroup(repoId: p.repo.id, title: " ", lines: ["a"]),
        TaskGroup(repoId: p.repo.id, title: "C", lines: ["a"], files: [downloads.appendingPathComponent("no").path]),
        TaskGroup(repoId: p.repo.id, title: "C", lines: ["a"], files: [downloads.path])
    ] {
        #expect(throws: RPCError.self) { try wrong.handle(p.store) }
    }
    #expect(try TaskList(repoId: p.repo.id).handle(p.store).count { $0.group == true } == 1)
    // The person's group may start with no tasks, for chosen lines to move into (⌥⌘G).
    let empty = try TaskGroup(repoId: p.repo.id, title: "Empty", lines: [" "], heading: "Tasks").handle(p.store)
    #expect(empty.group == true && empty.tasks.isEmpty)
}

/// An agent's group is one proposal of its three a turn, whatever its size, and holds twenty tasks at most; its lines
/// are proposals signed with the agent's chat.
@Test func anAgentsGroupIsOneProposal() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    try Sessions.$asker.withValue(p.agent.id) { () throws in
        let lines = (1...TaskGroup.most).map { "Point \($0)" }
        // An agent's group holds its tasks: none is no group, more than the most is two.
        #expect(throws: RPCError.self) { try TaskGroup(repoId: p.repo.id, title: "Empty", lines: []).handle(p.store) }
        #expect(throws: RPCError.self) {
            try TaskGroup(repoId: p.repo.id, title: "Too big", lines: lines + ["One more"]).handle(p.store)
        }
        let group = try TaskGroup(repoId: p.repo.id, title: "Call", lines: lines).handle(p.store)
        #expect(group.tasks.count == TaskGroup.most)
        #expect(group.tasks.allSatisfy { $0.proposed == true && $0.by == p.agent.id })
        // The full group takes no more lines, even one at a time.
        #expect(throws: RPCError.self) {
            try TaskAdd(repoId: p.repo.id, path: group.path, text: "Point 21").handle(p.store)
        }
        for n in 2...TaskAdd.proposalsPerTurn { _ = try TaskAdd(repoId: p.repo.id, text: "Found \(n)").handle(p.store) }
        #expect(throws: RPCError.self) {
            try TaskGroup(repoId: p.repo.id, title: "Again", lines: ["x"]).handle(p.store)
        }
    }
}

/// In a group a task's own line is the person's to close, as on the list; the steps under one are the agent's.
@Test func onlyThePersonClosesAGroupsTask() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let group = try TaskGroup(repoId: p.repo.id, title: "Call", lines: ["Table look"]).handle(p.store)
    let text = try String(contentsOfFile: group.path, encoding: .utf8) + "  - [ ] columns\n"
    try text.write(toFile: group.path, atomically: true, encoding: .utf8)
    let task = try #require(group.tasks.first), step = try #require(TaskLines.parse(text).first { $0.depth == 1 })
    try Sessions.$asker.withValue(p.agent.id) { () throws in
        #expect(throws: RPCError.self) {
            try TaskChange(path: group.path, task: TaskRef(task), state: .done).handle(p.store)
        }
        #expect(try TaskChange(path: group.path, task: TaskRef(step), state: .done).handle(p.store)?.state == .done)
    }
    #expect(try TaskChange(path: group.path, task: TaskRef(task), state: .done).handle(p.store)?.state == .done)
}

/// Files go beside a group's page, or beside the page a task grew into: a line with none grows one first (the
/// person's alone). A taken name gets a number; the list itself keeps no files.
@Test func filesAreKeptBesideTheTasksPage() throws {
    let p = try project()
    defer { try? FileManager.default.removeItem(at: p.root) }
    let shot = try file(p.root.appendingPathComponent("Desktop"), "shot.png")
    let group = try TaskGroup(repoId: p.repo.id, title: "Call", lines: ["a"], files: [shot]).handle(p.store)
    let again = try TaskAttach(path: group.path, files: [shot]).handle(p.store)
    #expect(again.map { ($0 as NSString).lastPathComponent } == ["shot 2.png"])
    let task = try TaskAdd(repoId: p.repo.id, text: "Search chats").handle(p.store)
    #expect(throws: RPCError.self) { try TaskAttach(path: task.path, files: [shot]).handle(p.store) }
    try Sessions.$asker.withValue(p.agent.id) { () throws in
        #expect(throws: RPCError.self) {
            try TaskAttach(path: task.path, task: TaskRef(task.task), files: [shot]).handle(p.store)
        }
    }
    let kept = try TaskAttach(path: task.path, task: TaskRef(task.task), files: [shot]).handle(p.store)
    let pages = try TaskList(repoId: p.repo.id).handle(p.store)
    let grown = try #require(pages.first { $0.slug == "search-chats" })
    #expect(grown.filePaths == kept && grown.files == ["shot.png"])
    #expect(pages.first { $0.isList == true }?.tasks.first?.page == "../search-chats/doc.md")
}

/// An agent attaches only files inside the project it works in, its branch's folder included: never one Kelp would
/// copy out of a place the agent's own rules keep it from.
@Test func anAgentAttachesOnlyFilesInItsProject() throws {
    let p = try project()
    defer {
        try? FileManager.default.removeItem(at: p.root)
        try? FileManager.default.removeItem(atPath: p.root.path + "-search")
    }
    let group = try TaskGroup(repoId: p.repo.id, title: "Call", lines: ["a"]).handle(p.store)
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: outside) }
    let secret = try file(outside, "id_rsa")
    let inBranch = try file(URL(fileURLWithPath: p.root.path + "-search"), "log.txt")
    let inProject = try file(p.root.appendingPathComponent("docs"), "spec.md")
    try Sessions.$asker.withValue(p.agent.id) { () throws in
        #expect(throws: RPCError.self) { try TaskAttach(path: group.path, files: [secret]).handle(p.store) }
        #expect(throws: RPCError.self) {
            try TaskGroup(repoId: p.repo.id, title: "Mine", lines: ["b"], files: [secret]).handle(p.store)
        }
        #expect(try TaskAttach(path: group.path, files: [inBranch, inProject]).handle(p.store).count == 2)
    }
    #expect(try TaskList(repoId: p.repo.id).handle(p.store).count { $0.title == "Mine" } == 0)
}

/// Where an agent's files go is held to its project as the files are: a task's link to a page of another project, a
/// link in place of the page's own `files`, and the same for a line added to a list that links there.
@Test func anAgentsFilesAndLinesStayInItsProject() throws {
    let p = try project(), other = try project(), fm = FileManager.default
    defer { [p.root, other.root].forEach { try? fm.removeItem(at: $0) } }
    let note = try file(p.root.appendingPathComponent("docs"), "note.txt")
    let theirs = URL(
        fileURLWithPath: try TaskGroup(repoId: other.repo.id, title: "Theirs", lines: ["a"]).handle(other.store).path)
    let base = p.root.appendingPathComponent(Artifacts.folder)
    let slug = theirs.deletingLastPathComponent().lastPathComponent
    let up = "../../../../\(other.root.lastPathComponent)/\(Artifacts.folder)/\(slug)"
    let group = try TaskGroup(repoId: p.repo.id, title: "Mine", lines: ["[x](\(up)/doc.md)", "b"]).handle(p.store)
    #expect(group.tasks.first?.page == up + "/doc.md")
    let linked = try TaskGroup(repoId: p.repo.id, title: "Linked", lines: ["c"]).handle(p.store)
    let outside = theirs.deletingLastPathComponent().appendingPathComponent("files")
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    try fm.createSymbolicLink(
        at: URL(fileURLWithPath: linked.path).deletingLastPathComponent().appendingPathComponent("files"),
        withDestinationURL: outside)
    try fm.createSymbolicLink(
        at: base.appendingPathComponent("tasks"), withDestinationURL: theirs.deletingLastPathComponent())
    let was = try String(contentsOf: theirs, encoding: .utf8)
    try Sessions.$asker.withValue(p.agent.id) { () throws in
        #expect(throws: RPCError.self) {
            try TaskAttach(path: group.path, task: TaskRef(group.tasks[0]), files: [note]).handle(p.store)
        }
        #expect(throws: RPCError.self) { try TaskAttach(path: linked.path, files: [note]).handle(p.store) }
        #expect(throws: RPCError.self) { try TaskAdd(repoId: p.repo.id, text: "Found").handle(p.store) }
        #expect(try TaskAttach(path: group.path, files: [note]).handle(p.store).count == 1)
    }
    #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
    #expect(try String(contentsOf: theirs, encoding: .utf8) == was)
}

/// A chat joins an issue's line only on a page of its own project: a page there may be a link out of it.
@Test func anAgentJoinsAnIssueOnlyInItsProject() throws {
    let p = try project(), other = try project(), fm = FileManager.default
    defer { [p.root, other.root].forEach { try? fm.removeItem(at: $0) } }
    let issue = "https://github.com/a/b/issues/1"
    let theirs = try TaskAdd(repoId: other.repo.id, text: "Theirs", issue: issue).handle(other.store).path
    _ = try TaskAdd(repoId: p.repo.id, text: "Mine").handle(p.store)
    let list = p.root.appendingPathComponent(Artifacts.folder + "/tasks/doc.md")
    try fm.removeItem(at: list)
    try fm.createSymbolicLink(at: list, withDestinationURL: URL(fileURLWithPath: theirs))
    let was = try String(contentsOfFile: theirs, encoding: .utf8)
    try Sessions.$asker.withValue(p.agent.id) { () throws in
        #expect(throws: RPCError.self) {
            try TaskAdd(repoId: p.repo.id, text: "x", issue: issue, chat: p.agent.id).handle(p.store)
        }
    }
    #expect(try String(contentsOfFile: theirs, encoding: .utf8) == was)
}
