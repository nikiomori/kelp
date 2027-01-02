import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// Someone else saves a file that has unsaved edits here.
extension AppOfItsOwn {
    private func edited(_ rig: AppRig, _ mine: String) async throws -> FileTab {
        try rig.write("cart.txt", "a\nb\nc\nd\n")
        let tab = FileTab(uri: TabURI.file(rig.workspace.path + "/cart.txt"), app: rig.app)
        await tab.loading?.value
        let editor = try #require(tab.editor)
        editor.apply(text: mine, selection: NSRange(location: 2, length: 0))
        return tab
    }
    private func disk(_ tab: FileTab) throws -> String { try String(contentsOfFile: tab.path, encoding: .utf8) }
    /// The other side saves, and the tab takes it in.
    private func saves(_ text: String, _ tab: FileTab) async throws {
        try text.write(toFile: tab.path, atomically: true, encoding: .utf8)
        #expect(try await waitFor(10) { tab.lastSaved == text })
        await tab.taking?.value
    }

    /// Other lines come into the text beside the edit. The file isn't written, Undo takes them out and leaves the edit,
    /// and a save writes both.
    @Test func otherLinesSavedByAnAgentComeInBesideTheEdit() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await edited(rig, "a\nmine\nc\nd\n")
        try await saves("0\na\nb\nc\ntheirs\n", tab)
        #expect(tab.editor?.text == "0\na\nmine\nc\ntheirs\n" && tab.isEdited)
        #expect(tab.editor?.selectedRange.location == 4)   // the caret stays at its text
        #expect(tab.conflicts?.bar.isHidden == true)
        #expect(try disk(tab) == "0\na\nb\nc\ntheirs\n")
        tab.editor?.textView.undoManager?.undo()
        #expect(tab.editor?.text == "a\nmine\nc\nd\n" && tab.isEdited)
        tab.editor?.textView.undoManager?.redo()
        #expect(await tab.save())
        #expect(try disk(tab) == "0\na\nmine\nc\ntheirs\n" && !tab.isEdited)
    }

    /// Lines both changed are settled in the text, one by one. Until the last one neither ⌘S, autosave nor closing
    /// writes, so no marker line gets into the file.
    @Test func sameLinesAreSettledInTheTextBeforeASave() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await edited(rig, "A  \nb\nc\nD\n")
        let theirs = "1\nb\nc\n4\n"
        try await saves(theirs, tab)
        let bar = try #require(tab.conflicts), open = tab.editor?.text
        rig.app.settings.set(SettingKeys.trimTrailingWhitespace, true)
        func words() -> [String] {
            bar.bar.allSubviews(of: NSTextField.self).map(\.stringValue)
                + bar.bar.allSubviews(of: TextButton.self).map(\.title)
        }
        tab.editor?.select(NSRange(location: 0, length: 0))
        #expect(!bar.bar.isHidden)
        #expect(words() == ["Changed by you and on disk · 1 of 2", "Keep Mine", "Use Disk", "Keep Both"])
        let holder = NSViewController()
        holder.view = tab.view
        rig.show(holder, 900, 300)
        #expect(await !tab.save())
        #expect(words().first == "cart.txt can’t be saved yet. Changes left to choose: 2")
        #expect(await !tab.writeAndClose())
        #expect(tab.editor?.text == open)   // nor tidied, as it isn't saved yet
        rig.app.settings.set(SettingKeys.autoSave, true)
        tab.edited(tab.editor?.text ?? "")
        let before = tab.saving
        tab.autosaving.flush()
        #expect(try await waitFor { tab.saving != before })
        await tab.saving?.value
        #expect(try disk(tab) == theirs)
        rig.app.settings.set(SettingKeys.autoSave, false)
        bar.accept(.current)
        #expect(words().first == "Changed by you and on disk · 1 of 1")
        #expect(await !tab.save())
        bar.accept(.incoming)
        #expect(tab.editor?.text == "A  \nb\nc\n4\n" && bar.bar.isHidden)
        tab.editor?.textView.undoManager?.undo()   // back to the last choice
        #expect(!bar.bar.isHidden)
        bar.accept(.both)
        #expect(await tab.save())
        #expect(try disk(tab) == "A\nb\nc\nD\n4\n")
    }

    /// A tab that goes with its workspace autosaves what it can, but not a text with pieces open.
    @Test func aDroppedTabDoesntSaveOpenPieces() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.settings.set(SettingKeys.autoSave, true)
        for (mine, saved) in [("a\nmine\nc\nd\n", "a\ntheirs\nc\nd\n"), ("a\nb\nc\nmine\n", "a\ntheirs\nc\nmine\n")] {
            var tab: FileTab? = try await edited(rig, mine)
            weak let dropped = tab
            try await saves("a\ntheirs\nc\nd\n", try #require(tab))
            tab?.autosaving.cancel()
            let path = try #require(tab?.path)
            tab = nil
            #expect(try await waitFor { dropped == nil })
            if mine.hasSuffix("d\n") {
                _ = try await rig.app.get(FilesRead(path: path))   // after a write sent as the tab went
                #expect(try String(contentsOfFile: path, encoding: .utf8) == saved)
            } else {
                #expect(try await waitFor { try String(contentsOfFile: path, encoding: .utf8) == saved })
            }
        }
    }

    /// An agent saving again while a piece is open brings its new lines in the same way.
    @Test func aSecondSaveComesInWhileAPieceIsOpen() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await edited(rig, "a\nmine\nc\nd\n")
        try await saves("a\ntheirs\nc\nd\n", tab)
        try await saves("a\ntheirs, later\nc\nD\n", tab)
        let text = try #require(tab.editor?.text)
        let pieces = MergeConflict.all(in: text)
        #expect(pieces.count == 1)
        #expect(pieces.first?.resolving(text, keeping: .current) == "a\nmine\nc\nD\n")
        #expect(pieces.first?.resolving(text, keeping: .incoming) == "a\ntheirs, later\nc\nD\n")
    }

    /// What is typed while the two are put together isn't lost.
    @Test func typingWhileAVersionIsTakenInIsKept() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await edited(rig, "a\nmine\nc\nd\n")
        let theirs = "a\nb\nc\ntheirs\n"
        tab.known = (try #require(tab.known).stamp, theirs)
        tab.takeIn(theirs)
        tab.editor?.apply(text: "more\na\nmine\nc\nd\n", selection: NSRange(location: 0, length: 0))
        #expect(try await waitFor { tab.editor?.text == "more\na\nmine\nc\ntheirs\n" })
    }
}

/// Only an edit of the last minute says who saved the file just now.
@MainActor @Test func anAgentIsNamedOnlyForAnEditJustMade() {
    let now = Date(timeIntervalSince1970: 10_000)
    func edit(_ agent: String, _ ago: Double) -> FileCard.Edit { .init(agent: agent, chat: nil, at: now - ago) }
    #expect(FileCard.justNow([edit("Codex", 300), edit("Claude Code", 2)], now: now) == "Claude Code")
    #expect(FileCard.justNow([edit("Codex", 300)], now: now) == nil)
    #expect(FileCard.justNow([], now: now) == nil)
}

/// Git's conflicts and pieces of unsaved edits in one file each get their own words and count.
@MainActor @Test func theBarNamesEachKindOfConflict() {
    let git = "<<<<<<< HEAD\na\n=======\nb\n>>>>>>> feature\n"
    let editor = CodeEditor(
        text: git + MergeConflict.piece(mine: "c\n", disk: "d\n", agent: "Codex"), url: URL(fileURLWithPath: "/t.txt"))
    let bar = ConflictBar(editor: editor)
    func words() -> [String] {
        bar.bar.allSubviews(of: NSTextField.self).map(\.stringValue)
            + bar.bar.allSubviews(of: TextButton.self).map(\.title)
    }
    #expect(words() == ["Merge conflict 1 of 1", "Accept Current", "Accept Incoming", "Accept Both"])
    bar.step(1)
    bar.step(1)
    editor.select(NSRange(location: git.utf16.count, length: 0))
    bar.caretMoved()
    #expect(words() == ["Changed by you and Codex · 1 of 1", "Keep Mine", "Use Disk", "Keep Both"])
}
