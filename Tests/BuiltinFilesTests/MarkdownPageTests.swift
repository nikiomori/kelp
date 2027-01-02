import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import DesignKit
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// A Markdown file's tab, which opens on the page it reads as.
extension OneAtATime {
    private static var windows: [NSWindow] = []

    private func open(_ text: String, _ url: URL, _ app: AppModel = AppModel()) -> MarkdownTab {
        _ = NSApplication.shared
        let tab = MarkdownTab(editor: CodeEditor(text: text, url: url), url: url, app: app)
        tab.tools.mouseDown = { false }   // the Mac's own may be held
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = tab.view
        Self.windows.append(window)
        tab.view.layoutSubtreeIfNeeded()
        return tab
    }

    /// ⇧⌘V turns the page to its Markdown and back; no preview is made for it, and there's no Split.
    @Test func aMarkdownFileIsWrittenOnItsPage() {
        let tab = open("# Plan\n\nWords\n", URL(fileURLWithPath: "/tmp/plan.md"))
        #expect(tab.writesOnPage && tab.editor.showsPage && tab.currentMode == "preview")
        #expect(tab.view.allSubviews(of: DropWebView.self).isEmpty && !tab.editor.view.isHidden)
        tab.cycleMode()
        #expect(!tab.editor.showsPage && tab.currentMode == "edit")
        #expect(tab.view.allSubviews(of: DropWebView.self).isEmpty && !tab.editor.view.isHidden)
        tab.cycleMode()
        #expect(tab.editor.showsPage)
        // ⌘F with the keys on something else in the tab: the text finds in itself.
        let find = NSMenuItem(title: "", action: #selector(MarkdownTab.performFindPanelAction(_:)), keyEquivalent: "")
        find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        tab.performFindPanelAction(find)
        #expect(tab.view.descendant(FindBar.self)?.isHidden == false)
        #expect(tab.view.allSubviews(of: DropWebView.self).isEmpty)
    }

    /// What a key adds to a file with Windows line ends has them too, and the caret stands where it does in any other.
    /// Once an agent has written the file with the other ends, keys add those.
    @Test func thePageKeepsTheFilesLineEnds() {
        let tab = open("One\r\n\r\nTwo\r\n", URL(fileURLWithPath: "/tmp/plan.md")), text = tab.editor.textView
        text.setSelectedRange(NSRange(location: 3, length: 0))
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.selectedRange().location == 7)
        text.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(tab.editor.text == "One\r\n\r\nx\r\n\r\nTwo\r\n")
        tab.editor.setText("One\n\nTwo\n")
        text.setSelectedRange(NSRange(location: 3, length: 0))
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        text.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(tab.editor.text == "One\n\nx\n\nTwo\n")
    }

    /// Turned to code, the text starts at the line numbers and ends at the pane's edge, wrapped or not, with none of the
    /// page's margins; and the status bar says where the caret is. In a window on screen, as only there a new margin
    /// tiles the scroll view at once.
    @Test(arguments: [false, true]) func codeHasNoneOfThePagesMargins(wraps: Bool) async throws {
        let text = "# Plan\n\n" + String(repeating: "Some words. ", count: 400)
        try await onScreen(text) { tab, markdown in
            let editor = markdown.editor, tv = editor.textView
            editor.wrapsHere = wraps
            editor.refreshAppearance()
            #expect(editor.showsPage && tv.textContainerInset.width > CodeEditor.inset.width)
            let bar = try #require(tab.view.descendant(EditorStatusBar.self))
            #expect(bar.allSubviews(of: NSTextField.self).contains { $0.stringValue == "Line 1, Column 3" })
            editor.face = .code
            tab.view.layoutSubtreeIfNeeded()
            #expect(tv.textContainerInset == CodeEditor.inset)
            let clip = try #require(tv.enclosingScrollView?.contentView)
            #expect(clip.contentInsets.left > 0)   // the line numbers are back
            #expect(tv.frame.maxX == clip.bounds.maxX || !wraps)
            #expect(tv.textContainer?.widthTracksTextView == wraps)
        }
    }

    /// A table's words wrap to the room there is, so they show at the size of the page's: in the column for one of HTML,
    /// and to the pane's right side for one of Markdown, whose short cells wrap too once there's no room for them.
    @Test func tablesWrapToTheirRoom() async throws {
        let words = String(repeating: "Words that go on. ", count: 40)
        let html = "<table>\n<tr>\n<td width=\"33%\">\(words)</td>\n<td>Two</td>\n</tr>\n</table>"
        let line = "|" + String(repeating: " Any CLI agent, and more |", count: 10) + "\n"
        let wide = line + "|" + String(repeating: "---|", count: 10) + "\n" + line
        let rig = try await AppRig(files: ["plan.md": "# Plan\n\n\(html)\n\n\(wide)"])
        defer { rig.done() }
        let tab = FileTab(uri: TabURI.file(rig.workspace.path + "/plan.md"), app: rig.app)
        await tab.loading?.value
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1500, height: 700), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = tab.view
        window.orderFront(nil)
        tab.view.layoutSubtreeIfNeeded()
        let editor = try #require(tab.markdown?.editor), tv = editor.textView
        #expect(try await waitFor(10) { tv.page.pictures.shown.count == 2 && tv.page.pictures.shown[1].picture != nil })
        let sizes = tv.page.pictures.shown.compactMap { $0.picture?.size.width }
        #expect(sizes.count == 2)
        #expect(sizes[0] > 400 && sizes[0] <= PageLook.column + 1, "\(sizes)")
        #expect(sizes[1] > PageLook.column && sizes[1] <= tv.tableRoom(left: 0) + 1, "\(sizes)")
    }

    /// The Markdown side has the page's left edge and nothing of a code editor's around the text, and no Wrap to click
    /// in the status bar, as it wraps by rules of its own. Turned to before the page's tables were drawn, it shows.
    @Test func theMarkdownLooksLikeThePage() async throws {
        try await onScreen("# Plan\n\nWords\n\n| A | B |\n|---|---|\n| 1 | 2 |\n") { tab, markdown in
            let editor = markdown.editor, tv = editor.textView
            let bar = try #require(tab.view.descendant(EditorStatusBar.self))
            @MainActor func offersWrap() -> Bool {
                bar.allSubviews(of: PointerButton.self).contains { $0.title == "Wrap" && !$0.isHidden }
            }
            let left = tv.textContainerOrigin.x
            markdown.cycleMode()
            tab.view.layoutSubtreeIfNeeded()
            #expect(editor.face == .written && tv.alphaValue == 1)
            #expect(tv.textContainerOrigin.x == left)
            #expect(!editor.scroll.rulersVisible && (editor.scroll as? EditorScrollView)?.marks.isHidden == true)
            #expect(tv.enclosingScrollView?.contentView.contentInsets.left == 0)
            bar.show(wrapping: true)
            #expect(!offersWrap())
            bar.wrapsItself = false
            #expect(offersWrap())
        }
    }

    /// A Markdown file's tab in a wide window on screen.
    private func onScreen(_ text: String, _ check: @MainActor (FileTab, MarkdownTab) throws -> Void) async throws {
        let rig = try await AppRig(files: ["plan.md": text])
        defer { rig.done() }
        let tab = FileTab(uri: TabURI.file(rig.workspace.path + "/plan.md"), app: rig.app)
        await tab.loading?.value
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1500, height: 700), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = tab.view
        window.orderFront(nil)
        tab.view.layoutSubtreeIfNeeded()
        try check(tab, try #require(tab.markdown))
    }

    /// A row that starts with marks (bold words, a link) stands where one without them does, with its bullet, number or
    /// box beside it.
    @Test func aRowCanStartWithHiddenMarks() throws {
        func tops(_ words: String) throws -> [CGFloat] {
            let starts = ["", "", "- ", "- ", "  - ", "1. ", "- [ ] ", "> ", "## "]
            let text = "# Plan\n\n" + starts.map { $0 + words + " and more\n" }.joined(separator: "\n") + "\nEnd\n"
            let view = open(text, URL(fileURLWithPath: "/tmp/rows.md")).editor.textView
            view.layoutManager?.ensureLayout(for: try #require(view.textContainer))
            return view.page.map.rows.map { view.lineRect(at: $0.text.location).minY }
        }
        let plain = try tops("Words")
        #expect(Set(plain).count == plain.count)
        for words in ["**Words**", "[Words](https://a.b)", "***Words***", "**[Words](https://a.b)**", "`Words`"] {
            #expect(try tops(words) == plain, "\(words)")
        }
    }

    /// Kelp's help, an agent's page and a file too long to write on this way keep the preview.
    @Test func whatIsReadKeepsThePreview() {
        let agents = URL(fileURLWithPath: "/tmp/kelp-page/.kelp/artifacts/plan/doc.md")
        #expect(!open("# Plan\n", agents).writesOnPage)
        let long = String(repeating: "Some words\n\n", count: CodeEditor.pageLimit / 12 + 1)
        let tab = open(long, URL(fileURLWithPath: "/tmp/long.md"))
        #expect(!tab.writesOnPage && !tab.editor.showsPage && !tab.web.isHidden)
    }

    private func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("kelp-page-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// `p.png` in `folder`, 120 wide.
    private func savePicture(in folder: URL, high: Int = 40) throws {
        let image = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("p.png"))
    }

    private func height(_ source: String, _ drawer: PageDrawer) async -> CGFloat {
        let object = PageObject(source: source, width: 700),
            editor = CodeEditor(text: "", url: URL(fileURLWithPath: "/tmp/a.md"))
        return await drawer.draw([object], text: editor.pageText, dark: false)[object]?.size.height ?? 0
    }

    /// All files draw their tables in one web page, one after another, and without leave to read their folder: Kelp
    /// waits for the system to give it, for seconds at worst.
    @Test func filesDrawTheirTablesInOneWebPage() async throws {
        let drawers = ["/tmp/one/", "/tmp/two/"].map { PageDrawer(folder: URL(fileURLWithPath: $0)) }
        try await waitFor {   // an earlier test's page may be drawing still
            let one = await height("| A |\n|---|\n| 1 |", drawers[0]), web = PageDrawer.spare
            let two = await height("| A |\n|---|\n| 1 |\n| 2 |", drawers[1])
            return one > 20 && two > one && web != nil && PageDrawer.spare === web && web?.url?.isFileURL != true
        }
    }

    /// A web page keeps the pictures it showed: one from the disk is drawn in another.
    @Test func aPictureIsDrawnAsItIsOnTheDiskNow() async throws {
        let folder = try newFolder(), drawer = PageDrawer(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        for high in [40, 80] {
            try savePicture(in: folder, high: high)
            let drawn = await height("![p](p.png)", drawer)
            #expect(drawn >= CGFloat(high) && drawn <= CGFloat(high + 12))
        }
    }

    /// A table and a picture are drawn as the reading page draws them, with their links, each once.
    @Test func aTableAndAPictureAreDrawnOnThePage() async throws {
        let folder = try newFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try savePicture(in: folder)
        PageDrawer.spare = nil   // the first page of a new one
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
        tab.tools.heading(2)   // again: back to text
        #expect(editor.text == "One\n\nTwo\n")
        for (command, text) in [
            (tab.tools.bullets, "- One\n\nTwo\n"), (tab.tools.numbered, "1. One\n\nTwo\n"),
            (tab.tools.tasks, "- [ ] One\n\nTwo\n"),
            (tab.tools.tasks, "One\n\nTwo\n")
        ] {
            command()
            #expect(editor.text == text)
        }
        tab.cycleMode()
        editor.textView.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(!bar.isHidden && shapes.isHidden && bar.frame.width < wide)
        tab.tools.bullets()
        #expect(editor.text == "- One\n\nTwo\n")
    }

    /// The Table command on a paragraph puts one under it, with the caret in its first cell.
    @Test func theTableCommandPutsOneUnderTheBlock() {
        let tab = open("One\n\nTwo\n", URL(fileURLWithPath: "/tmp/table.md"))
        tab.editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        tab.tools.table()
        #expect(tab.editor.text.hasPrefix("One\n\n|     |") && tab.editor.text.hasSuffix("|\n\nTwo\n"))
        #expect(tab.editor.selectedRange == NSRange(location: 7, length: 0))
    }

    /// A pasted picture is saved beside the file under its name and the next free number; a file from elsewhere is
    /// copied there, and one that's in the file's folder already stays where it is.
    @Test func aPictureIsSavedBesideTheFile() async throws {
        let rig = try await AppRig(files: ["c d.png": "c"])
        defer { rig.done() }
        let docs = URL(fileURLWithPath: rig.repo).appendingPathComponent("docs")
        try FileManager.default.createDirectory(
            at: docs.appendingPathComponent("art"), withIntermediateDirectories: true)
        for (name, text) in ["plan.md": "Plan\n", "plan-1.png": "taken", "art/b.png": "b"] {
            try rig.write("docs/" + name, text)
        }
        let tab = open("Plan\n", docs.appendingPathComponent("plan.md"), rig.app),
            save = try #require(tab.editor.savePicture)
        let png = Data("picture".utf8)
        for (image, address, saved) in [
            (.data(png), "plan-2.png", "picture"), (.data(png), "plan-3.png", "picture"),
            (.file(docs.appendingPathComponent("art/b.png")), "art/b.png", "b"),
            (.file(docs.deletingLastPathComponent().appendingPathComponent("c d.png")), "c%20d.png", "c")
        ] as [(PageImage, String, String)] {
            let made = try #require(await save(image))
            #expect(made.address == address)
            let path = try #require(address.removingPercentEncoding)
            #expect(try String(contentsOf: docs.appendingPathComponent(path), encoding: .utf8) == saved)
        }
        #expect(try String(contentsOf: docs.appendingPathComponent("plan-1.png"), encoding: .utf8) == "taken")
    }

    /// How a picture's path is written: one Markdown reads back, with a name for the words that stand for it.
    @Test func aPicturesPathIsWritten() {
        for (path, address, name) in [
            ("first-run.png", "first-run.png", "first-run"),
            ("shots/a b (1).png", "shots/a%20b%20%281%29.png", "a b (1)"),
            ("снимок [2].png", "%D1%81%D0%BD%D0%B8%D0%BC%D0%BE%D0%BA%20%5B2%5D.png", "снимок 2")
        ] {
            let written = PageTools.written(path)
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
