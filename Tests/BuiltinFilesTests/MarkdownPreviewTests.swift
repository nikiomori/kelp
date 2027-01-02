import AppKit
import Foundation
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// A window the preview sits in: kept, as a view only holds its window weakly.
@MainActor private enum PreviewWindow { static var kept: [NSWindow] = [] }

extension OneAtATime {
    /// A pause in the typing gives the page shown its new body in place: it used to load a new page each time, mermaid's
    /// and KaTeX's scripts read again and the reader's place put back.
    @Test func aPreviewTakesTheNewBodyInPlace() async throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/tmp/swap.md")
        let editor = CodeEditor(text: "# One\n", url: url)
        let tab = MarkdownTab(editor: editor, url: url, app: AppModel())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        tab.startInPreview = true   // as Kelp's help, which is read and not written on its page
        window.contentView = tab.view
        PreviewWindow.kept.append(window)
        func page(_ js: String) async -> Any? {
            try? await tab.web.evaluateJavaScript(js, contentWorld: MarkdownTab.world)
        }
        let heading = "document.querySelector('h1')?.textContent ?? ''"
        #expect(try await waitFor(10) { await page(heading) as? String == "One" && !tab.web.isLoading })
        _ = await page("window.kept = 1; true")
        editor.setText("# Two\n")
        tab.rerender()
        #expect(try await waitFor(10) { await page(heading) as? String == "Two" })
        #expect(await page("window.kept ?? 0") as? Int == 1)   // the same page
    }

    /// A Markdown tab that opens in its preview, as Kelp's help does, in a window kept off screen, once its page is drawn.
    private func preview(_ text: String, _ name: String, width: CGFloat = 700) async throws -> MarkdownTab {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/tmp/\(name).md")
        let tab = MarkdownTab(editor: CodeEditor(text: text, url: url), url: url, app: AppModel())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        tab.startInPreview = true
        window.contentView = tab.view
        PreviewWindow.kept.append(window)
        let drawn = try await waitFor(10) {
            await run("window.kelpToLine && document.querySelector('article') ? 1 : 0", in: tab) as? Int == 1
                && !tab.web.isLoading
        }
        #expect(drawn)
        return tab
    }

    /// A table has lines between its rows and nothing else drawn, its words start where the text does, and one wider
    /// than the column runs over the right margin instead of being cut at the column, but never past the pane or under
    /// the marks' column.
    @Test(arguments: [0, 300]) func aWideTableRunsPastTheColumn(marks: Int) async throws {
        let cells = (1...14).map { "a wider cell \($0)" }.joined(separator: " | ")
        let rule = Array(repeating: "---", count: 14).joined(separator: " | ")
        let text =
            "Words.\n\n| A | B |\n| --- | --: |\n| 1 | 2 |\n| 3 | 4 |\n\nx\n\n| \(cells) |\n| \(rule) |\n| \(cells) |\n"
        let tab = try await preview(text, "tables-\(marks)", width: 1200)
        _ = await run(
            "if (\(marks)) { document.body.style.cssText = '--column:\(marks)px;padding-right:\(marks)px' } true",
            in: tab)
        let seen = await run(
            """
            (() => {
              const at = e => e.getBoundingClientRect(), look = e => getComputedStyle(e);
              const [small, wide] = document.querySelectorAll('table'), words = document.querySelector('p');
              const cell = small.querySelector('tbody td');
              return {
                past: at(wide).right - at(words).right, room: innerWidth - \(marks) - at(wide).right,
                small: at(small).right < at(words).right, flush: at(cell).left - at(words).left,
                inset: look(cell).paddingLeft, side: look(cell).borderLeftWidth, line: look(cell).borderBottomWidth,
                end: look(small.querySelector('tbody tr:last-child td')).borderBottomWidth,
                head: look(small.querySelector('th')).textAlign, right: look(small.querySelectorAll('th')[1]).textAlign,
                stripe: look(small.querySelector('tbody tr:nth-child(2)')).backgroundColor
              };
            })()
            """, in: tab)
        let page = try #require(seen as? [String: Any])
        #expect((page["past"] as? Double ?? 0) > 20, "\(page)")
        #expect((page["room"] as? Double ?? -1) >= 15.5, "\(page)")
        #expect(page["small"] as? Bool == true)
        #expect(page["flush"] as? Double == 0)
        let look = ["inset", "side", "line", "end", "head", "right", "stripe"].map { page[$0] as? String }
        #expect(look == ["0px", "0px", "1px", "0px", "left", "right", "rgba(0, 0, 0, 0)"])
    }

    private func run(_ js: String, in tab: MarkdownTab) async -> Any? {
        try? await tab.web.evaluateJavaScript(js, contentWorld: MarkdownTab.world)
    }

    /// What ⌘C would write for the text between two elements, without the Mac's clipboard: the page's own `copy`
    /// event, with a clipboard of its own.
    private func copied(_ from: String, _ to: String, in tab: MarkdownTab) async -> [String] {
        await run(
            """
            (() => {
              const r = document.createRange(), s = getSelection(), box = new DataTransfer();
              r.setStart(document.querySelector('\(from)').firstChild, 0);
              const end = document.querySelector('\(to)');
              r.setEnd(end, end.childNodes.length);
              s.removeAllRanges(); s.addRange(r);
              document.querySelector('\(from)').dispatchEvent(
                new ClipboardEvent('copy', { clipboardData: box, bubbles: true, cancelable: true }));
              return [box.getData('text/html'), box.getData('text/plain')];
            })()
            """, in: tab) as? [String] ?? []
    }

    /// Text copied from the preview is the document's: no colours of the theme (it was pasted as light text on dark
    /// plates) and none of Kelp's line marks, with a part of a table still a table.
    @Test func aPreviewCopiesTheDocumentNotItsLook() async throws {
        let tab = try await preview(
            "# One\n\nSome **bold** [link](https://kelp.dev).\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n", "copy")
        let text = await copied("h1", "p", in: tab)
        try #require(text.count == 2)
        #expect(text[0].contains("One</h1>") && text[0].contains("<strong>bold</strong>"))
        #expect(text[0].contains(#"<a href="https://kelp.dev/">link</a>"#))
        #expect(!text[0].contains("color") && !text[0].contains("data-line"))
        #expect(text[1].contains("Some bold link."))
        let rows = await copied("tbody tr", "tbody tr:last-child", in: tab)
        #expect(rows.first?.hasPrefix("<table><tbody><tr>") == true, "\(rows)")
    }

    /// Copied as plain text (a terminal, a chat), a list keeps its bullets, numbers and ticks. One page shows each
    /// text in turn, with a last line that says which it is.
    @Test func aCopiedListKeepsItsMarks() async throws {
        let rows: [(text: String, from: String, to: String, plain: String)] = [
            (
                "## Moves\n\n- Theme\n- Keys, **only** some\n", "h2", "li:last-child",
                "Moves\n\n- Theme\n- Keys, only some"
            ),
            ("1. a\n2. b\n3. c\n", "li:nth-child(2)", "li:nth-child(3)", "2. b\n3. c"),
            ("5. a\n6. b\n", "li", "li:last-child", "5. a\n6. b"),
            ("- a\n  - b\n- c\n", "li", "ul", "- a\n  - b\n- c"),
            ("- [x] a\n- [ ] b\n", "li", "ul", "- [x] a\n- [ ] b"),
            ("- a\n\n- b\n", "li p", "li:last-child p", "- a\n- b"),
            ("Run\n\n```\nif x\n\n  y\n```\n", "p", "code", "Run\n\nif x\n\n  y"),
            ("| A | B |\n|---|---|\n| 1 | 2 |\n", "th", "td:last-child", "A\tB\n1\t2"),
            ("- some words\n", "li", "li", "some words")
        ]
        let tab = try await preview("Start\n", "plain")
        for (index, row) in rows.enumerated() {
            tab.editor.setText(row.text + "\nText \(index)\n")
            tab.rerender()
            let shown = "document.querySelector('article').textContent.trim().endsWith('Text \(index)') ? 1 : 0"
            try #require(try await waitFor(10) { await run(shown, in: tab) as? Int == 1 })
            #expect(await copied(row.from, row.to, in: tab).last == row.plain, "\(row.text)")
        }
    }

    /// A double-click is left to select the word under it. It used to jump to the source, in Split, which only a
    /// ⌘-click does now.
    @Test func aDoubleClickStaysInThePreview() async throws {
        let tab = try await preview("# One\n\nTwo words\n", "click")
        func click(_ kind: String, meta: Bool) async {
            _ = await run(
                """
                document.querySelector('p').dispatchEvent(new MouseEvent('\(kind)', { bubbles: true, metaKey: \(meta) }));
                1
                """, in: tab)
        }
        await click("dblclick", meta: false)
        await click("click", meta: false)
        #expect(tab.currentMode == "preview")   // a posted message comes before the script's answer
        await click("click", meta: true)
        #expect(try await waitFor(5) { tab.currentMode != "preview" })
    }

    /// On an agent's doc a double-click also opens the paragraph for typing. The word stays selected to copy, and leaving
    /// without a change leaves the paragraph as it was: it lost its bold and links until the page was drawn again.
    @Test func aDoubleClickOnADocKeepsTheWordAndTheFormatting() async throws {
        let tab = try await preview("Two **bold** words\n", "retype")
        let stubs = """
            window.kelpColumn = { el: (tag, name) => document.createElement(tag), post() {} };
            window.kelpMarks = { on: false, attach() {}, draw() {}, setOn() {} };
            """
        let doubleClick = """
            (() => {
              const p = document.querySelector('p'), was = p.innerHTML, s = getSelection();
              s.selectAllChildren(p.querySelector('strong'));
              p.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true }));
              const word = String(s), typing = p.isContentEditable;
              p.dispatchEvent(new Event('blur'));
              return [word, String(typing), String(p.innerHTML === was), String(p.isContentEditable)];
            })()
            """
        let found = await run(stubs + PageMarks.source(labels: [:]) + doubleClick, in: tab)
        #expect(found as? [String] == ["bold", "true", "true", "false"])
    }

    /// An agent writing to the file leaves what is selected in the blocks it didn't change, and the lines the blocks
    /// after its change stand on are the new ones.
    @Test func aSelectionOutlivesAChangeElsewhere() async throws {
        let tab = try await preview("# One\n\nKeep me\n\nOld\n\nLast\n", "keep")
        _ = await run("getSelection().selectAllChildren(document.querySelector('p')); 1", in: tab)
        for (text, words) in [
            ("# One\n\nKeep me\n\nNew\n\nLast\n", "One Keep me New Last"),
            ("# One\n\nAdded\n\nKeep me\n\nNew\n\nLast\n", "One Added Keep me New Last"),
            ("Keep me\n\nNew\n\nLast\n", "Keep me New Last")
        ] {
            tab.editor.setText(text)
            tab.rerender()
            let shown = "document.querySelector('article').textContent.trim().split(/\\s+/).join(' ')"
            #expect(try await waitFor(10) { await run(shown, in: tab) as? String == words })
            #expect(await run("String(getSelection())", in: tab) as? String == "Keep me")
            let lines = await run("[...document.querySelectorAll('[data-line]')].map(m => +m.dataset.line)", in: tab)
            let blocks = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            #expect(lines as? [Int] == blocks.filter { !$0.element.isEmpty }.map { $0.offset + 1 })
        }
    }

    /// A page opened in Source mode in a wide pane gives the source the whole pane. The divider used to go to the middle
    /// with the page hidden, and the source came out as wide as its gutter, so each parse colored an empty screen, which
    /// tree-sitter took as the whole file (220 ms a key in a 2 MB page).
    @Test func aPageOpenedInSourceModeFillsThePane() async throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/tmp/wide.md")
        let editor = CodeEditor(text: "# One\n", url: url)
        let tab = MarkdownTab(editor: editor, url: url, app: AppModel())
        _ = tab.view   // loading it sets the mode from the settings
        tab.modeSegment = 0   // before the tab has a size, as when it opens
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = tab.view
        PreviewWindow.kept.append(window)
        let fits = try await waitFor(3) {
            tab.split.bounds.width > 700 && editor.view.frame.width > tab.split.bounds.width - 10
        }
        #expect(fits, "\(editor.view.frame.width) of \(tab.split.bounds.width)")
    }
}
