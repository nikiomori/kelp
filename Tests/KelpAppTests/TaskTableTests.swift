import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinTasks
@testable import KelpKit

/// An app with one project: its list (a plain task, one that grew a page with two files, a proposal) and a group an
/// agent proposed, with notes and a file.
@MainActor private func tasksAndAGroup() -> AppModel {
    _ = NSApplication.shared
    let app = AppModel(builtins: [])
    let root = "/tmp/kelp-task-table/.kelp/artifacts"
    app.repos = [Repo(id: "r", name: "kelp", path: "/tmp/kelp-task-table")]
    let list = TaskPage(
        path: "\(root)/tasks/doc.md", slug: "tasks", title: "Tasks · kelp", modified: 100,
        tasks: [
            TaskLine(id: "a", text: "Fix the flaky browser test", line: 4, section: "Inbox"),
            TaskLine(id: "b", text: "[Attach files to a task](../attach/doc.md)", line: 5, section: "Inbox"),
            TaskLine(id: "c", text: "Rename Logbook?", line: 6, section: "Inbox", proposed: true, by: "s", at: 90)
        ], isList: true, sections: ["Inbox"])
    let attach = TaskPage(
        path: "\(root)/attach/doc.md", slug: "attach", title: "Attach files to a task", modified: 200,
        tasks: [TaskLine(id: "s1", text: "Copy into the task's folder", line: 7, section: "Plan")],
        goal: "a dropped file is kept", files: ["call.vtt", "whiteboard.png"], notes: "From the call: ⌘V too.")
    let call = TaskPage(
        path: "\(root)/call/doc.md", slug: "call", title: "Design call · Dec 20", modified: 300,
        tasks: [
            TaskLine(
                id: "g1", text: "Tasks tab: table look", line: 6, section: "Tasks", proposed: true, by: "s", at: 300),
            TaskLine(
                id: "g2", text: "Peek opens on a click", line: 7, section: "Tasks", proposed: true, by: "s", at: 300)
        ], group: true, files: ["design-call.vtt"], notes: "Agreed: a page per task.")
    app.latest(TasksEvent.self).byKey["r"] = TasksEvent(repo: "r", pages: [list, attach, call])
    return app
}

@MainActor private func shownTable() -> TasksController {
    let controller = TasksController(model: TasksModel(app: tasksAndAGroup()))
    controller.model.source = .project("r")
    controller.model.board = false
    _ = controller.view
    controller.view.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
    controller.viewDidAppear()
    return controller
}

@MainActor private func words(_ view: NSView) -> [String] {
    ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(words)
}

/// The table puts each task on one line with its facts in columns, under the headings of its groups: a group's
/// heading says how many of its tasks are open, its files, and offers Take All while an agent's proposals wait.
@MainActor @Test func theTableShowsEachTasksFactsInColumns() throws {
    let controller = shownTable(), table = controller.list
    #expect(table.table.tableColumns.map(\.title) == ["Name", "Status", "Agent", "Files", "Edited"])
    let headings = table.rows.compactMap { if case .heading(let s) = $0 { s } else { nil } }
    #expect(headings.map(\.title) == ["Inbox", "Attach files to a task › Plan", "Design call · Dec 20"])
    let group = try #require(headings.last)
    #expect(group.page?.group == true && group.open == 2 && group.proposals.count == 2)
    let heading = words(TaskHeading(controller.model.app, group, open: true))
    #expect(heading.contains("1 files") || heading.contains("1 file"))
    #expect(heading.contains { $0.hasPrefix("Proposed by") && $0.contains("notes") && $0.contains("design-call.vtt") })
    // A row's cells: its status, its files, when it changed.
    let row = try #require(table.rows.indices.first { table.task(at: $0)?.task.id == "b" })
    func cell(_ column: TaskTable.Column) -> [String] {
        let made = table.table.tableColumn(withIdentifier: .init(column.rawValue))
        return words(table.tableView(table.table, viewFor: made, row: row) ?? NSView())
    }
    #expect(cell(.status) == ["To do"])
    #expect(cell(.files) == ["2"])
    #expect(cell(.edited) == [shortAgo(Date(timeIntervalSince1970: 200))])
    let proposal = try #require(table.rows.indices.first { table.task(at: $0)?.task.id == "c" })
    #expect(
        words(table.tableView(table.table, viewFor: table.table.tableColumns[1], row: proposal) ?? NSView())
            == ["Proposed"])
}

/// News of tasks fills the rows on screen again: made anew, they stopped the window for a third of a second each time.
/// After each the table reads as one made for it (words, places, colours, what is hidden), its chosen tasks are chosen
/// and it hasn't scrolled, in the cells it had.
@MainActor @Test func aTableFilledAgainReadsAsANewOne() throws {
    let app = tasksAndAGroup(), model = TasksModel(app: app)
    model.start()
    defer { model.stop() }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 170), styleMask: [.titled], backing: .buffered,
        defer: false)
    func shown(_ list: TaskTable, _ source: TaskSource) {
        list.show(TaskViews.sections(model.rows, source, projectName: model.projectName, day: { "Day \($0)" }))
        if window.contentView !== list.scroll { window.contentView = list.scroll }
        window.display()
    }
    func read(_ view: NSView) -> String {
        guard !view.isHidden else { return "hidden" }
        let text = (view as? NSTextField).map {
            "\($0.stringValue) \($0.textColor ?? .clear) \($0.font?.pointSize ?? 0)"
        }
        let button = (view as? NSButton).map { "\($0.state.rawValue)" } ?? ""
        let own = "\(view.className) \(view.frame) \(view.alphaValue) \(view.toolTip ?? "") \(button)"
        return (["\(own) \(text ?? "")"] + view.subviews.map(read)).joined(separator: "\n")
    }
    func read(_ list: TaskTable) -> [Substring] {
        IndexSet(integersIn: Range(list.table.rows(in: list.table.visibleRect)) ?? 0..<0).flatMap { row in
            let view = list.table.rowView(atRow: row, makeIfNecessary: true)
            return "\(row) \(view?.isGroupRowStyle ?? false) \(view.map(read) ?? "")".split(separator: "\n")
        }
    }
    func cells(_ list: TaskTable) -> Set<NSView> { Set(list.table.allSubviews(of: TaskNameCell.self)) }
    let list = TaskTable(model: model)
    shown(list, .project("r"))
    let choose = { (ids: [String]) in
        list.table.selectRowIndexes(
            IndexSet(list.rows.indices.filter { ids.contains(list.task(at: $0)?.task.id ?? "") }),
            byExtendingSelection: false)
    }
    func pages(_ change: (inout [TaskPage]) -> Void) {
        var next = app.latest(TasksEvent.self, "r")?.pages ?? []
        change(&next)
        app.latest(TasksEvent.self).byKey["r"] = TasksEvent(repo: "r", pages: next)
    }
    var chat = Session(cwd: "/tmp", command: "claude")
    (chat.agent, chat.status) = ("claude", .waiting)
    app.sessions = [chat]
    let news: [(what: String, source: TaskSource, change: () -> Void)] = [
        ("an agent asks", .project("r"), { pages { $0[0].tasks[0].chats = [chat.id] } }),
        ("the chat goes", .project("r"), { app.sessions = [] }),
        ("a proposal is taken", .project("r"), { pages { $0[2].tasks[0].proposed = nil } }),
        ("the group's heading loses its second line", .project("r"), { pages { $0[2].tasks[1].proposed = nil } }),
        ("a task comes first", .project("r"), { pages { $0[0].tasks.insert(TaskLine(id: "n", text: "New"), at: 0) } }),
        ("a group folds", .project("r"), { model.folded = ["Inbox"] }),
        ("another list", .journal, { pages { $0[0].tasks[1].state = .cancelled } }),
        ("nothing in it", .tag("none"), {}),
        ("all of them", .all, { model.folded = [] })
    ]
    for (what, source, change) in news {
        choose(["a", "g1"])
        let chosen = Set(list.selected.map(\.id))
        change()
        shown(list, source)
        #expect(Set(list.selected.map(\.id)) == chosen.intersection(list.rows.compactMap { $0.id }), "\(what)")
        list.table.deselectAll(nil)
        let filled = read(list), other = TaskTable(model: model)
        shown(other, source)
        let fresh = read(other), odd = zip(filled, fresh).first { $0 != $1 }
        #expect(filled.count == fresh.count && odd == nil, "\(what): \(odd?.0 ?? "") — \(odd?.1 ?? "")")
        shown(list, source)
    }
    list.scroll.contentView.scroll(to: NSPoint(x: 0, y: 60))
    window.display()
    let before = cells(list)
    pages { $0[0].tasks[1].text = "Renamed" }
    shown(list, .all)
    #expect(list.scroll.contentView.bounds.minY == 60)
    #expect(before.count > 2 && cells(list).count { !before.contains($0) } <= 1, "made anew: \(cells(list).count)")
}

/// A window in front with the pointer where a test puts it.
final class PointedWindow: NSWindow {
    var pointer = NSPoint(x: -1, y: -1)
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    override var isKeyWindow: Bool { true }
}

/// ▶ and ⋯ under the pointer stay there when news fills the row again, and no other row shows them.
@MainActor @Test func theActionsStayUnderAStillPointer() throws {
    let controller = shownTable(), list = controller.list
    let window = PointedWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.titled], backing: .buffered,
        defer: false)
    window.contentView = controller.view
    window.display()
    let pointed = list.table.rect(ofRow: 2)
    window.pointer = list.table.convert(NSPoint(x: pointed.midX, y: pointed.midY), to: nil)
    /// The rows whose time gave way to the actions.
    func open() -> [Int] {
        list.rows.indices.filter { row in
            let cell = list.table.view(atColumn: 4, row: row, makeIfNecessary: false) as? TaskEditedCell
            return cell?.subviews.first { $0 is NSTextField }?.isHidden == true
        }
    }
    let event = try #require(
        NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
    #expect(open().isEmpty)
    try #require(list.table.rowView(atRow: 2, makeIfNecessary: true)).mouseEntered(with: event)
    #expect(open() == [2])
    let sections = TaskViews.sections(controller.model.rows, .all, day: { _ in "" })
    list.show(sections)
    window.display()
    #expect(open() == [2])
}

/// Each column's title starts where the words of its rows start: at the column's edge, "Name" touched the list beside
/// it, and every title stood left of its column's words.
@MainActor @Test func aColumnsTitleStartsWhereItsRowsDo() throws {
    let table = shownTable().list
    let row = try #require(table.rows.indices.first { table.task(at: $0)?.task.id == "b" })
    for (column, inset) in [(0, Metrics.inset), (1, Metrics.gapWide), (4, Metrics.gapWide)] {
        let made = table.table.tableColumns[column]
        let cell = try #require(table.tableView(table.table, viewFor: made, row: row))
        cell.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        cell.layoutSubtreeIfNeeded()
        let first = try #require(controls(cell).first)   // the name's box, a fact's words
        #expect(
            first.alignmentRect(forFrame: first.convert(first.bounds, to: cell)).minX == inset, "\(made.title)’s rows")
        #expect((made.headerCell as? IndentedHeaderCell)?.indent == inset, "\(made.title)")
    }
}
@MainActor private func controls(_ view: NSView) -> [NSControl] {
    ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(controls)
}

/// A heading's chevron folds its group shut and opens it again; the other groups keep their rows.
@MainActor @Test func aGroupFoldsShut() async throws {
    let controller = shownTable(), table = controller.list
    let count = { table.rows.count { if case .task = $0 { true } else { false } } }
    #expect(count() == 6)
    controller.model.folded.insert("Design call · Dec 20")
    #expect(try await waitFor(5) { count() == 4 })
    controller.model.folded.remove("Design call · Dec 20")
    #expect(try await waitFor(5) { count() == 6 })
}

/// A click shows the task's page beside the table, which narrows to its names; ↑ ↓ move the page along with the
/// chosen task, and Escape closes it.
@MainActor @Test func aTasksPageShowsBesideTheTable() throws {
    let controller = shownTable(), table = controller.list
    #expect(controller.peek.isHidden)
    let a = try #require(table.rows.firstIndex { if case .task(let r) = $0 { r.task.id == "a" } else { false } })
    let row = try #require(table.task(at: a))
    controller.showPage(.task(row.id))
    #expect(!controller.peek.isHidden && controller.peek.target == .task(row.id))
    #expect(table.table.tableColumns.filter { !$0.isHidden }.map(\.title) == ["Name"])
    table.table.selectRowIndexes([a + 1], byExtendingSelection: false)
    #expect(controller.peek.target == .task(try #require(table.task(at: a + 1)).id))
    controller.cancelOperation(nil)
    #expect(controller.peek.isHidden && controller.peek.target == nil)
    #expect(table.table.tableColumns.allSatisfy { !$0.isHidden })
}

/// The page beside the table takes the room it's given: the window keeps its size, closed or open.
@MainActor @Test func theWindowKeepsItsSizeWithThePage() throws {
    let controller = TasksController(model: TasksModel(app: tasksAndAGroup()))
    controller.model.source = .project("r")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.titled], backing: .buffered,
        defer: true)
    window.contentView = controller.view
    controller.viewDidAppear()
    window.layoutIfNeeded()
    #expect(controller.view.frame.size == NSSize(width: 1200, height: 760))
    let row = try #require(controller.model.rows.first)
    controller.showPage(.task(row.id))
    window.layoutIfNeeded()
    #expect(controller.view.frame.size == NSSize(width: 1200, height: 760))
    #expect(abs(controller.peek.frame.width - (1200 - Metrics.sourceList - Metrics.hairline) * 3 / 5) <= 1)
}

/// The page finds what it shows in the model: a task by its row, a group by its page with its tasks.
@MainActor @Test func thePageFindsItsTaskOrGroup() throws {
    let model = shownTable().model
    let row = try #require(model.rows.first { $0.task.id == "b" })
    #expect(TaskPeek.row(model, row.id)?.task.title == "Attach files to a task")
    let group = try #require(TaskPeek.group(model, "/tmp/kelp-task-table/.kelp/artifacts/call/doc.md"))
    #expect(group.page.notes == "Agreed: a page per task." && group.rows.compactMap(\.task.id) == ["g1", "g2"])
    #expect(TaskPeek.group(model, "/nowhere/doc.md") == nil)
}

/// A page's tab keeps what it shows in its address, a task's row id or a group's file, with any character in it.
@Test(arguments: [
    TaskPeek.Target.task("/p/.kelp/artifacts/tasks/doc.md#7f3a"), .task("/p q/.kelp/artifacts/tasks/doc.md#12"),
    .group("/p/.kelp/artifacts/design-call: dec 20/doc.md")
])
@MainActor func aPagesTabKeepsWhatItShows(target: TaskPeek.Target) {
    #expect(TaskPageTab.target(TaskPageTab.uri(target)) == target)
}
@Test(arguments: ["task:", "task:page:/x", "tasks:", "task:task"])
@MainActor func anAddressThatNamesNothingShowsNothing(uri: String) {
    #expect(TaskPageTab.target(uri) == nil)
}

extension OneAtATime {
    /// Several lines pasted into Quick Entry offer a group, one task a line, named with today's date until the person
    /// names it; or one task of them all. One line is one task, as before.
    @Test func severalLinesInQuickEntryOfferAGroup() throws {
        _ = NSApplication.shared
        let app = AppModel(builtins: [])
        let entry = app.part { QuickEntry(app: app) }
        entry.show(repo: nil)
        defer {
            for panel in NSApp.windows where panel is NSPanel {
                panel.makeFirstResponder(nil)
                panel.orderOut(nil)
            }
        }
        entry.field.stringValue = "- [ ] Tasks tab: table look\n2. Paste many lines\n\n* Attach files"
        entry.offerGroup()
        #expect(entry.items == ["Tasks tab: table look", "Paste many lines", "Attach files"])
        #expect(entry.asGroup && entry.kind.label(forSegment: 0) == "3 tasks in a group")
        #expect(entry.groupName.stringValue == Date().formatted(.dateTime.month(.abbreviated).day()))
        entry.kind.selectedSegment = 1
        #expect(!entry.asGroup)
        entry.kind.selectedSegment = 0
        entry.field.stringValue = "One line"
        entry.offerGroup()
        #expect(!entry.asGroup)
        entry.field.stringValue = ""
    }
}

extension AppOfItsOwn {
    /// ⌥⌘G's group: a page of its own the chosen lines move to, with their chats; a pasted picture and dropped files
    /// are kept with a task, which grows a page for them.
    @Test func chosenLinesBecomeAGroupAndFilesAreKept() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let names = TaskListNames(title: "Tasks", inbox: "Inbox")
        var added: [TaskAdd.Result] = []
        for text in ["Table look", "Peek on a click", "Stays"] {
            added.append(
                try await rig.client.call(TaskAdd(repoId: rig.project.id, text: text, chat: nil, names: names)))
        }
        let list = TaskPage(
            path: added[0].path, slug: "tasks", title: "Tasks", tasks: added.map(\.task), isList: true)
        let rows = TaskViews.rows([(rig.project.id, [list])], session: { _ in nil })
        let page = try #require(await TaskActions.makeGroup(rig.app, Array(rows.prefix(2)), named: "Design call"))
        let pages = try await rig.client.call(TaskList(repoId: rig.project.id))
        let group = try #require(pages.first { $0.path == page.path })
        #expect(group.group == true && group.tasks.map(\.title) == ["Table look", "Peek on a click"])
        #expect(pages.first { $0.isList == true }?.tasks.map(\.title) == ["Stays"])

        // A picture on the pasteboard is saved and kept with the task.
        let model = TasksModel(app: rig.app)
        model.start()
        defer { model.stop() }
        let stays = try #require(rows.last)
        #expect(try await waitFor(10) { model.rows.contains { $0.task.id == stays.task.id } })
        let board = NSPasteboard(name: .init("kelp-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let picture = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            rect.fill()
            return true
        }
        board.writeObjects([picture])
        #expect(TaskPeek.paste(model, .task(stays.id), from: board))
        board.clearContents()   // something else is copied before the picture is saved
        #expect(
            try await waitFor(10) {
                let pages = rig.app.latest(TasksEvent.self, rig.project.id)?.pages ?? []
                return pages.contains { $0.title == "Stays" && $0.files == ["Pasted Image.png"] }
            })
        // An empty pasteboard keeps nothing.
        #expect(!TaskPeek.paste(model, .task(stays.id), from: board))
    }
}

/// Two pages of hand-written tasks (no ids) of the rig's project, and their rows as the lists read them.
@MainActor private func handWritten(_ rig: AppRig) async throws -> (pages: [URL], rows: (String) throws -> TaskRow) {
    let texts = [
        "# One\n\n## Now\n- [ ] A\n  - [ ] a step\n- [ ] B\n- [ ] C\n- [ ] Stays\n",
        "# Two\n\n## Now\n- [ ] D\n- [ ] E\n"
    ]
    var files: [URL] = []
    for (title, text) in zip(["One", "Two"], texts) {
        let made = try await rig.client.call(TaskGroup(repoId: rig.project.id, title: title, lines: []))
        let page = URL(fileURLWithPath: made.path)
        try text.write(to: page, atomically: true, encoding: .utf8)
        files.append(page)
    }
    let pages = try await rig.client.call(TaskList(repoId: rig.project.id))
    let rows = TaskViews.rows([(rig.project.id, pages)], session: { _ in nil })
    return (files, { title in try #require(rows.first { $0.task.title == title }) })
}

extension AppOfItsOwn {
    /// Tasks with no ids, from several pages, all move into a group in the order they were chosen in, and a step chosen
    /// with its task goes with it, once.
    @Test func handWrittenTasksBecomeAGroupInTheirOrder() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let (files, row) = try await handWritten(rig)
        let chosen = try ["A", "a step", "D", "B", "E", "C"].map(row)
        let page = try #require(await TaskActions.makeGroup(rig.app, chosen, named: "Call"))
        let group = TaskLines.parse(try String(contentsOfFile: page.path, encoding: .utf8))
        #expect(group.map(\.title) == ["A", "a step", "D", "B", "E", "C"])
        #expect(group.map(\.depth) == [0, 1, 0, 0, 0, 0])
        #expect(
            try files.map { TaskLines.parse(try String(contentsOf: $0, encoding: .utf8)).map(\.title) } == [
                ["Stays"], []
            ])
    }
}

extension OneAtATime {
    /// Several tasks with no ids are all removed at once, whichever comes first; a step that wasn't chosen stays.
    @Test(.timeLimit(minutes: 1)) func severalHandWrittenTasksAreRemovedAtOnce() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let (files, row) = try await handWritten(rig)
        func shown(_ style: NSWindow.StyleMask) -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: style, backing: .buffered,
                defer: true)
            window.orderFrontRegardless()   // a window never on screen gets no sheet
            return window
        }
        // A question another test left, on a window Kelp puts none on: it stays as it is.
        let other = shown(.borderless), left = NSWindow()
        other.beginSheet(left) { _ in }
        let window = shown(.titled)
        defer {
            other.endSheet(left)
            for window in [other, window] { window.orderOut(nil) }
        }
        let chosen = try ["A", "D", "B", "C", "E"].map(row)
        let asking = windowAsking()
        let removing = Task { await TaskActions.remove(rig.app, chosen, question: "Remove 5 tasks?") }
        #expect(try await waitFor(10) { asking() != nil }, "\(windowsAsking())")
        let parent = try #require(asking()), sheet = try #require(parent.attachedSheet)
        parent.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        #expect(await removing.value)
        #expect(other.attachedSheet === left)
        let tasks = try files.map { TaskLines.parse(try String(contentsOf: $0, encoding: .utf8)) }
        #expect(tasks.map { $0.map(\.title) } == [["a step", "Stays"], []])
        #expect(tasks[0].map(\.depth) == [0, 0])
    }
}
