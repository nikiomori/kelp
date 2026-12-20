import AppKit
import Carbon
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinTasks
@testable import KelpKit

/// The Tasks tab over a real daemon: lines written through it land on the project's list, the tab reads them back
/// through the project's watch, a chat's work moves a line into Now (its question first), the board puts each line in
/// its column, and Quick Entry offers the list's headings. With KELP_SHOT set it writes pictures of the list, the
/// board, the page a task grew into and Quick Entry (windows a test draws stay unseen).
@MainActor @Test func theTasksTabGathersAProjectsLines() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    let app = rig.app, repo = rig.project.id
    let names = TaskListNames(title: "Tasks", inbox: "Inbox")
    func add(_ text: String, under: String? = nil, issue: String? = nil, chat: String? = nil) async throws
        -> TaskAdd.Result
    {
        try await rig.client.call(
            TaskAdd(repoId: repo, under: under, text: text, issue: issue, chat: chat, names: names))
    }
    _ = try await add("Dark diff theme #design")
    _ = try await add("Ru dates in CI Runs", issue: "https://github.com/o/r/issues/212")
    let inset = try await add("Fix the inset in the limits card", under: "Now", chat: "c-work")
    _ = try await add("Push notifications on the phone", under: "Now", chat: "c-asks")
    let search = try await add("Search the chats' history", under: "Now")
    let grown = try #require(
        try await rig.client.call(
            TaskChange(path: search.path, task: TaskRef(search.task), grow: "Plan", goalLabel: "Done when")))
    let page = URL(fileURLWithPath: search.path).deletingLastPathComponent()
        .appendingPathComponent(try #require(grown.page)).standardizedFileURL.path
    _ = try await rig.client.call(TaskAdd(repoId: repo, path: page, under: "Plan", text: "Index the transcripts"))
    let ollama = try await add("Ollama and llama.cpp", under: "Later")
    _ = try await rig.client.call(TaskChange(path: ollama.path, task: TaskRef(ollama.task), state: .done))
    #expect(inset.task.chats == ["c-work"])

    for (id, status, title) in [
        ("c-work", AgentStatus.working, "Inset"), ("c-asks", .waiting, "Wake the phone")
    ] {
        var chat = Session(id: id, worktreeId: rig.workspace.id, cwd: rig.repo, command: "claude")
        chat.agent = Session.claudeAgent
        chat.status = status
        chat.title = title
        app.sessions.append(chat)
    }

    let controller = TasksController(model: TasksModel(app: app))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.titled], backing: .buffered,
        defer: true)
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = controller.view
    controller.viewDidAppear()
    let model = controller.model
    model.source = .all
    #expect(try await waitFor(10) { model.rows.count == 7 })

    // All: the open tasks, by project and place; the step under the grown page is its page's.
    let all = TaskViews.sections(model.rows, .all, projectName: model.projectName, day: { _ in "" })
    #expect(all.flatMap(\.rows).count == 6)
    #expect(all.map(\.title).contains { $0 == "Search the chats' history › Plan" })
    // Now: the question first, then the work.
    model.source = .now
    let now = TaskViews.sections(model.rows, .now, day: { _ in "" })
    #expect(
        now.map { $0.rows.map(\.task.title) } == [
            ["Push notifications on the phone"], ["Fix the inset in the limits card"]
        ])
    #expect(TaskViews.counts(model.rows, [.inbox, .waiting, .journal]) == [.inbox: 2, .waiting: 1, .journal: 1])
    // The board: each task in its column, worked out.
    let board = Dictionary(
        uniqueKeysWithValues: TaskViews.board(model.rows, .all, inPR: { _ in false }).map {
            ($0.column, $0.rows.map(\.task.title))
        })
    #expect(board[.working] == ["Push notifications on the phone", "Fix the inset in the limits card"])
    #expect(board[.plan] == ["Search the chats' history"])
    #expect(board[.done] == ["Ollama and llama.cpp"])
    // The grown page's goal is read from its line; Quick Entry offers the list's headings.
    #expect(
        try await waitFor(10) {
            app.latest(TasksEvent.self, repo)?.pages.contains { $0.title == "Search the chats' history" } == true
        })

    guard let dir = ProcessInfo.processInfo.environment["KELP_SHOT"] else { return }
    model.source = .now
    try await shootTasks(controller.view, window, "tasks-now", dir)
    model.source = .all
    try await shootTasks(controller.view, window, "tasks-all", dir)
    model.board = true
    try await shootTasks(controller.view, window, "tasks-board", dir)
    model.board = false
    let entry = app.part { QuickEntry(app: app) }
    entry.show(repo: repo)
    if let panel = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible }), let view = panel.contentView {
        try await shootTasks(view, panel, "tasks-quick-entry", dir)
        // Several lines pasted in offer a group.
        entry.field.stringValue = "Tasks tab: table look\nPaste many lines → many tasks\nAttach files to a task"
        entry.offerGroup()
        try await shootTasks(try #require(panel.contentView), panel, "tasks-quick-entry-group", dir)
        entry.field.stringValue = ""
        entry.offerGroup()
        panel.orderOut(nil)
    }
    // The page beside the table: a task that grew a page, with its goal and steps.
    let searchRow = try #require(model.rows.first { $0.task.title == "Search the chats' history" })
    controller.showPage(.task(searchRow.id))
    try await shootTasks(controller.view, window, "tasks-page", dir)
    controller.closePage()
    // A group an agent proposed, with its notes and a file: its heading offers Take All, and its page shows beside.
    let call = rig.root.appendingPathComponent("design-call.vtt")
    try "WEBVTT\n\n00:01 Anna: paste a screenshot straight in\n".write(to: call, atomically: true, encoding: .utf8)
    let group = try await rig.client.call(
        TaskGroup(
            repoId: repo, title: "Design call · Dec 20",
            lines: ["Tasks tab: table look", "Paste many lines → many tasks", "Peek opens on a click"],
            notes: "Anna and the team on the Tasks tab. Agreed: a table, a page per task, files kept with the project.",
            files: [call.path]))
    let proposed = try String(contentsOfFile: group.path, encoding: .utf8)
        .replacing(#/<!-- k:([0-9a-f]+) -->/#) {
            "<!-- k:\($0.output.1) proposed by:s at:\(Int(Date().timeIntervalSince1970)) -->"
        }
    try proposed.write(toFile: group.path, atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { model.rows.count { $0.task.proposed == true && $0.page.group == true } == 3 })
    try await shootTasks(controller.view, window, "tasks-group", dir)
    controller.showPage(.group(group.path))
    try await shootTasks(controller.view, window, "tasks-group-page", dir)
}

extension OneAtATime {
    /// The board searches as the list does, words and `#tags`, its Done column too; a search that finds nothing says
    /// so over the board.
    @Test(arguments: [
        ("inset", ["Fix the inset"]), ("#design", ["Dark diff #design"]), ("ru STRINGS", ["Ru strings"]),
        ("", ["Dark diff #design", "Fix the inset", "Ru strings"]), ("nothing like it", [])
    ])
    func theBoardShowsOnlyWhatASearchFinds(find: String, titles: [String]) async throws {
        let app = threeTasks()
        let controller = TasksController(model: TasksModel(app: app))
        let model = controller.model
        _ = controller.view
        model.start()
        model.source = .all
        model.board = true
        model.find = find
        let cards = {
            cells(in: controller.board.scroll).compactMap { $0.accessibilityLabel() }
                .compactMap { $0.split(separator: ",").first.map(String.init) }.sorted()
        }
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        let said = { all(controller.empty).compactMap { ($0 as? NSTextField)?.stringValue } }
        #expect(
            try await waitFor(5) {
                cards() == titles && controller.empty.showing == titles.isEmpty
                    && said().contains("No Tasks Found") == titles.isEmpty
            }, "\(cards()) \(controller.empty.showing) \(said())")
    }

    /// A window with the Tasks tab keeps its width, in List and in Board view: the board's columns, too many for the
    /// tab, scroll sideways instead of widening the window.
    @Test(arguments: [false, true]) func aWindowWithTheTasksTabKeepsItsWidth(board: Bool) async throws {
        let controller = TasksController(model: TasksModel(app: threeTasks()))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .resizable],
            backing: .buffered, defer: true)
        window.contentView = NSView()
        window.contentView?.pin(controller.view)   // held by constraints, as the editor area holds a tab
        let model = controller.model
        model.start()
        model.source = .all
        model.board = board
        #expect(try await waitFor(5) { !board || cells(in: controller.board.scroll).count == 3 })
        window.layoutIfNeeded()
        #expect(window.frame.width == 900, "the window grew to \(window.frame.width)")
        let scroll = controller.board.scroll
        if board {
            #expect(try #require(scroll.documentView).frame.width > scroll.contentView.bounds.width)
        }
    }

    /// A change that leaves a task on the board keeps its card (a search that still finds it, its chat's news): the
    /// same view, so a card under the pointer or held down stays so. Only what comes or goes is added or taken away.
    @Test func theBoardKeepsTheCardsOfTasksThatStay() async throws {
        let controller = TasksController(model: TasksModel(app: threeTasks()))
        let model = controller.model
        _ = controller.view
        model.start()
        model.source = .all
        model.board = true
        let shown = { cells(in: controller.board.scroll).map(ObjectIdentifier.init) }
        #expect(try await waitFor(5) { shown().count == 3 })
        let before = Set(shown())
        model.find = "i"   // all three have an "i"
        await mainActorTurns()
        #expect(Set(shown()) == before)
        model.find = "inset"
        #expect(try await waitFor(5) { shown().count == 1 })
        #expect(before.isSuperset(of: shown()))
        // Each column is as tall as what it holds now, its cards hanging inside it.
        model.find = ""
        #expect(try await waitFor(5) { shown().count == 3 })
        controller.view.layoutSubtreeIfNeeded()
        for cell in cells(in: controller.board.scroll) {
            let card = try #require(cell.superview), column = try #require(card.superview)
            #expect(column.bounds.insetBy(dx: -0.5, dy: -0.5).contains(card.frame), "\(card.frame) in \(column.bounds)")
        }
    }
}

/// An app with one project whose list has three tasks: two open, one done today.
@MainActor private func threeTasks() -> AppModel {
    _ = NSApplication.shared
    let app = AppModel()
    app.repos = [Repo(id: "r", name: "kelp", path: "/tmp/kelp-board-search")]
    let list = TaskPage(
        path: "/tmp/kelp-board-search/.kelp/artifacts/tasks/doc.md", slug: "tasks", title: "Tasks · kelp",
        tasks: [
            TaskLine(id: "a", text: "Dark diff #design", line: 4, section: "Inbox"),
            TaskLine(id: "b", text: "Fix the inset", line: 7, section: "Now"),
            TaskLine(
                id: "c", text: "Ru strings", state: .done, line: 9, section: "Now", at: Date().timeIntervalSince1970)
        ], isList: true, sections: ["Inbox", "Now"])
    app.latest(TasksEvent.self).byKey["r"] = TasksEvent(repo: "r", pages: [list])
    return app
}

/// The task cells under `view`, in its subviews' order.
@MainActor private func cells(in view: NSView) -> [TaskCell] {
    ((view as? TaskCell).map { [$0] } ?? []) + view.subviews.flatMap { cells(in: $0) }
}

/// Writes a picture of `view` once it is laid out.
@MainActor private func shootTasks(_ view: NSView, _ window: NSWindow, _ name: String, _ dir: String) async throws {
    for _ in 0..<4 {
        await mainActorTurns()
        view.layoutSubtreeIfNeeded()
    }
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    withExtendedLifetime(window) {}
    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
}

extension OneAtATime {
    // A hot key and a key window are the process's own: one at a time.
    /// Quick Entry comes in as Quick Open does, growing as it fades in, and Escape fades it away before it goes.
    @Test func quickEntryComesAndGoesAsQuickOpenDoes() async throws {
        _ = NSApplication.shared
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let app = AppModel(builtins: [])
        let entry = app.part { QuickEntry(app: app) }
        entry.show(repo: nil)
        let panel = try #require(NSApp.windows.first { $0 is NSPanel && $0.isVisible && $0.level == .floating })
        defer {
            panel.makeFirstResponder(nil)
            panel.orderOut(nil)
        }
        #expect(panel.contentView?.layer?.animation(forKey: NSWindow.comingIn) != nil && panel.alphaValue < 1)
        panel.cancelOperation(nil)
        #expect(panel.isGoingAway)
        #expect(try await waitFor(5) { !panel.isVisible })
    }

    /// Quick Entry's hot key (⌃⌥⌘T, which macOS leaves free, unlike ⌃⌥Space, its next input source) opens the panel.
    @Test func theHotKeyOpensQuickEntry() async throws {
        let app = AppModel(builtins: [])
        let entry = app.part { QuickEntry(app: app) }
        // The system's answer is noErr on a Mac with a person at it; CI's runners have no session to grant hot keys in.
        entry.hotKey.register()
        defer { entry.hotKey.unregister() }
        var event: EventRef?
        CreateEvent(
            nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone),
            &event)
        var id = EventHotKeyID(signature: QuickEntry.signature, id: 1)
        SetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        #expect(try await waitFor(5) { NSApp.windows.contains { $0 is NSPanel && $0.isVisible } })
        // Leaves no field of the panel in the responder chain: a later test's Find would go to it.
        for panel in NSApp.windows where panel is NSPanel {
            panel.makeFirstResponder(nil)
            panel.orderOut(nil)
        }
    }

    // A sheet goes on the process's front window: one at a time.
    /// Remove asks first, naming the task, as every removal does: Cancel keeps the line on its page, Remove takes it.
    @Test func removingATaskAsksFirst() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let added = try await rig.client.call(
            TaskAdd(
                repoId: rig.project.id, text: "Dark diff theme", names: TaskListNames(title: "Tasks", inbox: "Inbox")))
        let page = TaskPage(path: added.path, slug: "tasks", title: "Tasks", tasks: [added.task], isList: true)
        let row = try #require(TaskViews.rows([(rig.project.id, [page])], session: { _ in nil }).first)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.orderFrontRegardless()   // a window never on screen gets no sheet
        defer { window.orderOut(nil) }
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        for confirmed in [false, true] {
            let removing = Task { await TaskActions.remove(rig.app, [row]) }
            let asking = { NSApp.windows.first { $0.attachedSheet != nil } }
            #expect(try await waitFor(10) { asking() != nil })
            let parent = try #require(asking()), sheet = try #require(parent.attachedSheet)
            let words = all(try #require(sheet.contentView)).compactMap { ($0 as? NSTextField)?.stringValue }
            #expect(words.contains("Remove “Dark diff theme”?"), "\(words)")
            parent.endSheet(sheet, returnCode: confirmed ? .alertFirstButtonReturn : .alertSecondButtonReturn)
            #expect(await removing.value == confirmed)
            #expect(try String(contentsOfFile: added.path, encoding: .utf8).contains("Dark diff theme") == !confirmed)
        }
    }
}

/// Before the tab shows, the lines aren't asked for: it says nothing yet, rather than "No Tasks Yet" for a moment, and
/// the board keeps its empty columns out of sight until the lines are in.
@MainActor @Test func theTasksTabSaysNothingBeforeItReads() {
    let controller = TasksController(model: TasksModel(app: AppModel(builtins: [])))
    controller.model.board = true
    _ = controller.view
    #expect(!controller.empty.showing)
    #expect(controller.board.scroll.isHidden)
    controller.viewDidAppear()
    #expect(controller.empty.showing)   // no project: nothing to wait for
    #expect(!controller.board.scroll.isHidden)
}

/// A card on the board lights up under the pointer, and goes back to its rest fill when the pointer leaves.
@MainActor @Test func aBoardCardLightsUnderThePointer() throws {
    let app = AppModel(builtins: [])
    let list = TaskPage(
        path: "/tmp/kelp-board-hover/.kelp/artifacts/tasks/doc.md", slug: "tasks", title: "Tasks",
        tasks: [TaskLine(id: "a", text: "Fix the inset", line: 4, section: "Inbox")], isList: true,
        sections: ["Inbox"])
    let board = TaskBoard(model: TasksModel(app: app))
    board.show([(.ideas, TaskViews.rows([("r", [list])], session: app.session))])
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    let card = try #require(all(board.scroll).first { $0 is TaskCell }?.superview)
    func event(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.enterExitEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
    }
    let rest = card.layer?.backgroundColor
    card.mouseEntered(with: try event(.mouseEntered))
    #expect(card.layer?.backgroundColor != rest)
    card.mouseExited(with: try event(.mouseExited))
    #expect(card.layer?.backgroundColor == rest)
}
