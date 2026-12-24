import AppKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinFiles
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
}

extension NSRect {
    fileprivate var middle: NSPoint { NSPoint(x: minX + 10, y: midY) }
}
