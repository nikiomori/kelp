import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinTasks
@testable import EditorKit
@testable import KelpKit

/// A task's notes and steps are written on its page in place (`TaskWords`), over a real daemon and its files.
extension AppOfItsOwn {
    @MainActor fileprivate struct Shown {
        let rig: AppRig, controller: TasksController, window: NSWindow
        var words: TaskWords { controller.peek.words }
        var editor: CodeEditor? { words.field?.editor }
        func row(_ title: String) -> TaskRow? { controller.model.rows.first { $0.task.title == title } }
        func type(_ text: String) {
            editor?.textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    /// The Tasks tab over a project whose list is `list`.
    private func show(_ list: String) async throws -> Shown {
        let rig = try await AppRig()
        rig.app.extensions.reload()   // Files offers the field
        let made = try await rig.client.call(
            TaskAdd(
                repoId: rig.project.id, text: "x", chat: nil, names: TaskListNames(title: "Tasks", inbox: "Inbox")))
        try list.write(toFile: made.path, atomically: true, encoding: .utf8)
        let controller = TasksController(model: TasksModel(app: rig.app))
        controller.model.source = .all
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = controller.view
        controller.viewDidAppear()
        let count = TaskLines.parse(list).count
        #expect(try await waitFor(10) { controller.model.rows.count == count && !controller.model.waiting })
        return Shown(rig: rig, controller: controller, window: window)
    }

    /// A task that's a line with no id gets its page with the first words, which go on being typed in the same field;
    /// the task on show stays the same one. Nothing is made until then.
    @Test func theFirstWordsMakeATaskAPage() async throws {
        let shown = try await show("# Tasks\n\n## Inbox\n- [ ] Other\n- [ ] Attach files\n")
        defer { shown.rig.done() }
        let row = try #require(shown.row("Attach files"))
        #expect(row.task.id == nil && row.grownPage == nil)
        shown.controller.showPage(.task(row.id))
        let editor = try #require(shown.editor), field = try #require(shown.words.field)
        #expect(field.path == nil && editor.placeholder != nil)
        shown.window.contentView?.layoutSubtreeIfNeeded()
        #expect(editor.view.window === shown.window)   // it's on the page
        shown.window.makeFirstResponder(editor.textView)
        for letter in "From the call" { shown.type(String(letter)) }
        #expect(await field.save())
        let path = try #require(field.path)
        #expect(
            try String(contentsOfFile: path, encoding: .utf8)
                == "# Attach files\n\n**Done when:** \n\nFrom the call\n")
        #expect(try await waitFor(10) { shown.row("Attach files")?.grownPage != nil })
        let grown = try #require(shown.row("Attach files"))
        #expect(grown.task.id != nil)
        #expect(try await waitFor(5) { shown.controller.peek.target == .task(grown.id) })
        #expect(shown.words.field === field && shown.window.firstResponder === editor.textView)
        #expect(try await waitFor(10) { grown.grown(in: shown.pages)?.notes == "From the call" })
        // The menu bar's commands act on the field that has the keys.
        editor.textView.setSelectedRange(NSRange(location: 0, length: 4))
        shown.rig.app.extensions.run("markdown.bold", [:])
        #expect(editor.text == "**From** the call")
        editor.textView.setSelectedRange(NSRange(location: editor.textView.length, length: 0))
        // Another task's page: this one's words are kept, the other's are its own.
        shown.type("!")
        shown.controller.showPage(.task(try #require(shown.row("Other")).id))
        #expect(shown.words.field !== field && shown.editor?.text == "")
        #expect(try await waitFor(10) { try String(contentsOfFile: path, encoding: .utf8).contains("the call!") })
    }

    /// Files dropped on the page of a task that's a line make its page too, and the words written next go into it.
    @Test func filesMakeATaskAPageForItsWords() async throws {
        let shown = try await show("# Tasks\n\n## Inbox\n- [ ] Attach files <!-- k:a1b2 -->\n")
        defer { shown.rig.done() }
        shown.controller.showPage(.task(try #require(shown.row("Attach files")).id))
        let field = try #require(shown.words.field)
        shown.editor?.takeFiles?([URL(fileURLWithPath: shown.rig.repo + "/f.txt")])
        #expect(try await waitFor(10) { field.path != nil })
        shown.type("Notes")
        #expect(await field.save())
        let page = try String(contentsOfFile: try #require(field.path), encoding: .utf8)
        #expect(page == "# Attach files\n\n**Done when:** \n\nNotes\n")
        #expect(try await waitFor(10) { shown.pages.contains { $0.files == ["f.txt"] } })
    }

    /// The steps are lines of the page: a click on a proposal's box takes it, ▶ is offered for an open one no agent is
    /// on, and starting one names the line it stands on in the file.
    @Test func aTasksStepsAreInItsWords() async throws {
        let shown = try await show("# Tasks\n\n## Inbox\n- [ ] [Attach](../attach/doc.md) <!-- k:a1b2 -->\n")
        defer { shown.rig.done() }
        let folder = shown.rig.repo + "/.kelp/artifacts/attach"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let text = "# Attach\n\nNotes\n\n- [ ] Copy\n- [ ] Name it <!-- k:c3d4 proposed by:s at:1 -->\n- [x] Done\n"
        try text.write(toFile: folder + "/doc.md", atomically: true, encoding: .utf8)
        shown.controller.showPage(.task(try #require(shown.row("Attach")).id))
        #expect(try await waitFor(10) { shown.editor?.text.hasPrefix("Notes") == true })
        let editor = try #require(shown.editor), rows = editor.textView.page.map.rows
        #expect(rows.map { editor.textView.step($0) } == [nil, .open, .proposed, .plain])
        #expect(editor.textView.takeStep(rows[2]))
        #expect(try await waitFor(15) { !editor.text.contains("proposed") })
        #expect(editor.textView.page.map.rows.map { editor.textView.step($0) } == [nil, .open, .open, .plain])
        // A chat at work on a step: there's nothing to start on it.
        var chat = Session(
            id: "c", worktreeId: shown.rig.workspace.id, cwd: shown.rig.repo, command: "claude")
        chat.agent = Session.claudeAgent
        chat.status = .working
        shown.rig.app.sessions.append(chat)
        editor.steps?.run(3)   // Copy, on the fifth line of its file: it gets an id and a chat's place to start
        #expect(try await waitFor(15) { editor.text.contains("- [ ] Copy <!-- k:") })
        #expect(editor.steps?.state("- [ ] Copy <!-- k:e5f6 chats:c -->") == .plain)
    }

    /// A group's notes are written on in place too, and its tasks stay below them.
    @Test func aGroupsNotesAreWrittenInPlace() async throws {
        let shown = try await show("# Tasks\n\n## Inbox\n- [ ] Other\n")
        defer { shown.rig.done() }
        let group = try await shown.rig.client.call(
            TaskGroup(repoId: shown.rig.project.id, title: "Call", lines: ["One", "Two"], notes: "Agreed."))
        #expect(try await waitFor(10) { shown.row("Two") != nil })
        let before = try String(contentsOfFile: group.path, encoding: .utf8)
        shown.controller.showPage(.group(group.path))
        #expect(try await waitFor(10) { shown.editor?.text == "Agreed." })
        shown.editor?.textView.setSelectedRange(NSRange(location: 6, length: 0))
        shown.type(" on Friday")
        #expect(await shown.words.field?.save() == true)
        #expect(
            try String(contentsOfFile: group.path, encoding: .utf8)
                == before.replacingOccurrences(of: "Agreed.", with: "Agreed on Friday."))
    }

    /// Escape in the words closes the page beside the table, and what was typed is in its file.
    @Test func escapeInTheWordsClosesThePage() async throws {
        let shown = try await show("# Tasks\n\n## Inbox\n- [ ] Attach files <!-- k:a1b2 -->\n")
        defer { shown.rig.done() }
        shown.controller.showPage(.task(try #require(shown.row("Attach files")).id))
        shown.window.contentView?.layoutSubtreeIfNeeded()
        shown.window.makeFirstResponder(shown.editor?.textView)
        shown.type("Kept")
        #expect(shown.controller.peek.words.field?.isEdited == true)
        shown.editor?.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(shown.controller.peek.isHidden)
        #expect(
            try await waitFor(10) {
                try shown.row("Attach files")?.grownPage.map {
                    try String(contentsOfFile: $0, encoding: .utf8).contains("Kept")
                } == true
            })
    }

    /// The words are as high as they are on the page, and the page grows with them as they're typed.
    @Test func thePageGrowsWithItsWords() async throws {
        let shown = try await show("# Tasks\n\n## Inbox\n- [ ] Attach files <!-- k:a1b2 -->\n")
        defer { shown.rig.done() }
        shown.controller.showPage(.task(try #require(shown.row("Attach files")).id))
        shown.window.contentView?.layoutSubtreeIfNeeded()
        let editor = try #require(shown.editor), line = editor.textView.page.look.sizes.line
        #expect(try await waitFor(5) { editor.view.frame.height == line })
        shown.type("One\n\nTwo\n\nThree")
        #expect(
            try await waitFor(5) {
                shown.window.contentView?.layoutSubtreeIfNeeded()
                return editor.view.frame.height >= 3 * line
                    && editor.view.frame.height == editor.view.intrinsicContentSize.height
            })
        #expect(editor.view.frame.width >= 300)
    }
}

extension AppOfItsOwn.Shown {
    @MainActor fileprivate var pages: [TaskPage] { rig.app.latest(TasksEvent.self, rig.project.id)?.pages ?? [] }
}
