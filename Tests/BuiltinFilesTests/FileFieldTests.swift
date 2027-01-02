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

/// The words of a page written on inside another built-in's page (`FileField`), over a real daemon: the first ones make
/// the file, they save themselves, and what an agent writes meanwhile comes in.
extension OneAtATime {
    private static var fieldWindows: [NSWindow] = []

    private func show(_ field: FileField) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered,
            defer: true)
        window.contentView = field.view
        Self.fieldWindows.append(window)
        window.makeFirstResponder(field.editor.textView)
    }
    private func type(_ words: String, in field: FileField) {
        field.editor.textView.insertText(words, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    private func field(
        _ rig: AppRig, _ path: String?, make: @escaping @MainActor () async -> String? = { nil }
    ) -> FileField {
        let place = PageFieldPlace(path: path, folder: rig.repo, make: make) { picture, _ in
            "files/" + (picture as NSString).lastPathComponent
        }
        let field = FileField(app: rig.app, place: place)
        show(field)
        return field
    }

    /// The words alone are on the field; the title and the facts go back into the file as they were, and what an agent
    /// adds to the file joins the words typed since.
    @Test func aFieldWritesItsWordsIntoTheirFile() async throws {
        let head = "# Attach\n\n**Done when:** kept\n\n"
        let rig = try await AppRig(files: ["doc.md": head + "One\n\nTwo\n"])
        defer { rig.done() }
        let path = rig.repo + "/doc.md", read = { try String(contentsOfFile: path, encoding: .utf8) }
        let field = field(rig, path)
        #expect(try await waitFor(10) { field.editor.text == "One\n\nTwo" })
        #expect(field.fileLine(1) == 5 && !field.isEdited)
        field.editor.textView.setSelectedRange(NSRange(location: 3, length: 0))
        type(" more", in: field)
        #expect(field.isEdited)
        #expect(await field.save())
        #expect(try read() == head + "One more\n\nTwo\n" && !field.isEdited)

        type(" words", in: field)
        try rig.write("doc.md", "# Attach\n\n**Done when:** kept safe\n\nOne more\n\nTwo\n\nThree\n")
        #expect(try await waitFor(15) { field.editor.text == "One more words\n\nTwo\n\nThree" })
        #expect(
            try await waitFor(15) {
                try read() == "# Attach\n\n**Done when:** kept safe\n\nOne more words\n\nTwo\n\nThree\n"
            })
        #expect(await field.close())
    }

    /// With no file yet the first words make one, once; what's typed while it's made stays, and goes into it.
    @Test func aFieldsFirstWordsMakeItsFile() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let path = rig.repo + "/new.md"
        var made = 0, works = false
        let field = field(rig, nil) {
            made += 1
            await Task.yield()
            guard works else { return nil }
            try? rig.write("new.md", "# Attach\n\n**Done when:** \n\n")
            return path
        }
        #expect(!field.isEdited && field.path == nil)
        #expect(await field.save() && made == 0)
        type("N", in: field)
        #expect(field.isEdited)
        await field.opening?.value
        #expect(made == 1 && field.path == nil && field.editor.text == "N" && field.isEdited)   // it couldn't
        works = true
        for letter in "otes" { type(String(letter), in: field) }
        #expect(await field.save())
        #expect(made == 2 && field.path == path && field.editor.text == "Notes" && !field.isEdited)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "# Attach\n\n**Done when:** \n\nNotes\n")
        #expect(field.editor.textView.undoManager?.canUndo == true)
        // Bold from the menu bar, as in a file's tab.
        field.editor.textView.selectAll(nil)
        PageTools(editor: field.editor, url: field.editor.url, app: rig.app).bold()
        #expect(field.editor.text == "**Notes**")
        #expect(await field.close())
    }

    /// Words typed while the page is made some other way, with words of its own, go under those.
    @Test func wordsTypedBeforeTheFileGoUnderIts() async throws {
        let rig = try await AppRig(files: ["doc.md": "# Attach\n\nTheirs\n"])
        defer { rig.done() }
        let field = field(rig, nil)
        type("Mine", in: field)
        field.made(rig.repo + "/doc.md")
        #expect(try await waitFor(10) { field.editor.text == "Theirs\n\nMine" })
        #expect(await field.save())
        #expect(
            try String(contentsOfFile: rig.repo + "/doc.md", encoding: .utf8) == "# Attach\n\nTheirs\n\nMine\n")
    }

    /// What a crash left of a field's words comes back in it.
    @Test func aFieldsWordsComeBackAfterACrash() async throws {
        let rig = try await AppRig(files: ["doc.md": "# Attach\n\nOne\n"])
        defer { rig.done() }
        let path = rig.repo + "/doc.md", backup = UnsavedBackup(app: rig.app, uri: TabURI.file(path))
        backup.keep("# Attach\n\nOne more\n")
        backup.waiting.flush()
        let field = field(rig, path)
        #expect(try await waitFor(10) { field.editor.text == "One more" })
        #expect(await field.save())
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "# Attach\n\nOne more\n")
    }

    /// The menu bar's commands (Bold) act on the field with the caret in the window that has the keys.
    @Test func theMenusCommandsAreForTheFieldWithTheKeys() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let fields = [field(rig, nil), field(rig, nil)]
        for field in fields {
            let tools = try #require(Builtins.writing(rig.app, in: field.view.window))
            #expect(tools.editor === field.editor)
        }
    }

    /// A picture dropped before there's a file makes it too, and the page writes it by the path it's kept at.
    @Test func aPictureMakesAFieldsFile() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let field = field(rig, nil) {
            try? rig.write("new.md", "# Attach\n\n")
            return rig.repo + "/new.md"
        }
        let save = try #require(field.editor.savePicture)
        #expect(await save(.data(Data("picture".utf8)))?.address == "files/Pasted%20Image.png")
        #expect(field.path == rig.repo + "/new.md")
    }

    /// A file that can't be read says so in the words' place, and Try Again reads it.
    @Test func aFieldSaysWhyItCantRead() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let field = field(rig, rig.repo + "/late.md")
        #expect(try await waitFor(10) { field.file?.failure != nil })
        #expect(try await waitFor(10) { field.editor.view.isHidden })
        try rig.write("late.md", "# Attach\n\nHere\n")
        let again = try #require(field.view.first(TextButton.self))
        click(again)
        #expect(try await waitFor(10) { field.editor.text == "Here" && !field.editor.view.isHidden })
    }

    /// It's as high as its words, with nothing over them.
    @Test func aFieldsHeightIsItsWords() async throws {
        let rig = try await AppRig(files: ["doc.md": "# Attach\n\nOne\n"])
        defer { rig.done() }
        let field = field(rig, rig.repo + "/doc.md")
        #expect(try await waitFor(10) { field.editor.text == "One" })
        let line = field.editor.textView.page.look.sizes.line
        #expect(field.height(at: 500) == line)
        field.editor.setText(String(repeating: "word ", count: 80))
        #expect(field.height(at: 500) == field.editor.view.intrinsicContentSize.height)
        #expect(field.height(at: 250) > field.height(at: 500))
    }
}

extension NSView {
    fileprivate func first<Part: NSView>(_ type: Part.Type) -> Part? {
        self as? Part ?? subviews.lazy.compactMap { $0.first(type) }.first
    }
}
