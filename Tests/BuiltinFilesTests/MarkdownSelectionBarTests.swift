import AppKit
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// The Markdown editor's formatting: a bar floats over a selection, the strip's buttons hide on the page.
extension OneAtATime {
    @Test func aBarFloatsOverASelectionAndGoesWithIt() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/tmp/bar.md")
        let editor = CodeEditor(text: "# Plan\n\nWrite the spec.\n", url: url)
        let tab = MarkdownTab(editor: editor, url: url, app: AppModel())
        var held = true
        tab.tools.mouseDown = { held }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = tab.view
        tab.view.layoutSubtreeIfNeeded()
        if tab.currentMode != "edit" { tab.cycleMode() }   // preview → edit
        tab.view.layoutSubtreeIfNeeded()
        let bar = try #require(tab.view.subviews.first { $0 is MarkdownSelectionBar })
        editor.textView.setSelectedRange(NSRange(location: 14, length: 2))
        #expect(bar.isHidden)   // still dragging
        held = false
        editor.textView.setSelectedRange(NSRange(location: 14, length: 4))   // "the "
        #expect(!bar.isHidden)
        let word = try #require(editor.selectionRect)
        #expect(bar.frame.minY >= tab.view.convert(word, from: editor.view).maxY)   // above it (the view isn't flipped)
        editor.textView.setSelectedRange(NSRange(location: 14, length: 0))
        #expect(bar.isHidden)
        editor.textView.setSelectedRange(NSRange(location: 14, length: 4))
        tab.cycleMode()   // its Markdown → its page, where the bar stands over the same word
        #expect(tab.currentMode == "preview" && editor.showsPage)
        #expect(!bar.isHidden)
        let shown = try #require(editor.selectionRect)
        #expect(bar.frame.minY >= tab.view.convert(shown, from: editor.view).maxY)
        tab.tools.bold()
        #expect(editor.text == "# Plan\n\nWrite **the** spec.\n")
    }
}
