import AppKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinFiles
@testable import DesignKit
@testable import EditorKit
@testable import KelpKit

/// A Markdown file's tab, which opens on the page it reads as.
extension OneAtATime {
    private static var windows: [NSWindow] = []

    private func open(_ text: String, _ url: URL) -> MarkdownTab {
        _ = NSApplication.shared
        let tab = MarkdownTab(editor: CodeEditor(text: text, url: url), url: url, app: AppModel())
        tab.mouseDown = { false }   // the Mac's own may be held
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = tab.view
        Self.windows.append(window)
        tab.view.layoutSubtreeIfNeeded()
        return tab
    }

    /// ⇧⌘V turns the page to its Markdown and back; the preview isn't built for it, and there's no Split.
    @Test func aMarkdownFileIsWrittenOnItsPage() {
        let tab = open("# Plan\n\nWords\n", URL(fileURLWithPath: "/tmp/plan.md"))
        #expect(tab.writesOnPage && tab.editor.showsPage && tab.currentMode == "preview")
        #expect(tab.web.isHidden && !tab.editor.view.isHidden)
        tab.cycleMode()
        #expect(!tab.editor.showsPage && tab.currentMode == "edit")
        #expect(tab.web.isHidden && !tab.editor.view.isHidden)
        tab.cycleMode()
        #expect(tab.editor.showsPage)
    }

    /// Kelp's help, an agent's page and a file too long to write on this way keep the preview.
    @Test func whatIsReadKeepsThePreview() {
        let agents = URL(fileURLWithPath: "/tmp/kelp-page/.kelp/artifacts/plan/doc.md")
        #expect(!open("# Plan\n", agents).writesOnPage)
        let long = String(repeating: "Some words\n\n", count: CodeEditor.pageLimit / 12 + 1)
        let tab = open(long, URL(fileURLWithPath: "/tmp/long.md"))
        #expect(!tab.writesOnPage && !tab.editor.showsPage && !tab.web.isHidden)
    }

    /// A table and a picture are drawn as the reading page draws them, with their links, each once.
    @Test func aTableAndAPictureAreDrawnOnThePage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("p.png"))
        let text = "| A | B |\n|---|---|\n| [x][site] | 2 |\n\n![p](p.png)\n\nWords\n\n[site]: https://a.b/c\n"
        let tab = open(text, folder.appendingPathComponent("plan.md")), editor = tab.editor
        let shown = {
            editor.textView.page.map.rows.prefix(2).map {
                editor.object(at: editor.textView.lineRect(at: $0.text.location).middle)
            }
        }
        #expect(try await waitFor(15) { shown().allSatisfy { ($0?.picture?.size.height ?? 0) > 20 } })
        let (table, picture) = (shown()[0]?.picture, shown()[1]?.picture)
        #expect(table?.links.map(\.address) == ["https://a.b/c"])
        #expect((40...52).contains(picture?.size.height ?? 0))   // the picture on a line of its own
        // Typing under them doesn't draw them again.
        editor.textView.setSelectedRange((text as NSString).range(of: "Words"))
        editor.textView.insertText("More", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(shown()[0]?.picture?.image === table?.image)
    }

    /// "Text ▾" in the bar says what the paragraph is and turns it into another; Markdown as it's written has none, and
    /// the menu's commands do the same on the page as there.
    @Test func theBarTurnsAParagraph() throws {
        let tab = open("One\n\nTwo\n", URL(fileURLWithPath: "/tmp/turn.md")), editor = tab.editor
        let bar = try #require(tab.view.subviews.first { $0 is MarkdownSelectionBar })
        let shapes = try #require(bar.descendant(PointerPopUpButton.self))
        editor.textView.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(!bar.isHidden && !shapes.isHidden && shapes.title == "Text")
        let item = try #require(shapes.menu?.items.first { $0.title == "Heading 2" })
        (item.target as? ClosureTarget)?.fire()
        #expect(editor.text == "## One\n\nTwo\n")
        #expect(shapes.title == "Heading 2")
        let wide = bar.frame.width
        tab.heading(2)   // again: back to text
        #expect(editor.text == "One\n\nTwo\n")
        for (command, text) in [
            (tab.bullets, "- One\n\nTwo\n"), (tab.numbered, "1. One\n\nTwo\n"), (tab.tasks, "- [ ] One\n\nTwo\n"),
            (tab.tasks, "One\n\nTwo\n")
        ] {
            command()
            #expect(editor.text == text)
        }
        tab.cycleMode()
        editor.textView.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(!bar.isHidden && shapes.isHidden && bar.frame.width < wide)
        tab.bullets()
        #expect(editor.text == "- One\n\nTwo\n")
    }

    /// The Table command on a paragraph puts one under it, with the caret in its first cell.
    @Test func theTableCommandPutsOneUnderTheBlock() {
        let tab = open("One\n\nTwo\n", URL(fileURLWithPath: "/tmp/table.md"))
        tab.editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        tab.table()
        #expect(tab.editor.text.hasPrefix("One\n\n|     |") && tab.editor.text.hasSuffix("|\n\nTwo\n"))
        #expect(tab.editor.selectedRange == NSRange(location: 7, length: 0))
    }

    /// How a picture's path is written: one Markdown reads back, with a name for the words that stand for it.
    @Test func aPicturesPathIsWritten() {
        for (path, address, name) in [
            ("first-run.png", "first-run.png", "first-run"),
            ("shots/a b (1).png", "shots/a%20b%20%281%29.png", "a b (1)"),
            ("снимок [2].png", "%D1%81%D0%BD%D0%B8%D0%BC%D0%BE%D0%BA%20%5B2%5D.png", "снимок 2")
        ] {
            let written = MarkdownTab.written(path)
            #expect(written.address == address && written.name == name)
        }
    }
}

extension NSView {
    fileprivate func descendant<Part: NSView>(_ type: Part.Type) -> Part? {
        self as? Part ?? subviews.lazy.compactMap { $0.descendant(type) }.first
    }
}

extension NSRect {
    fileprivate var middle: NSPoint { NSPoint(x: minX + 10, y: midY) }
}
