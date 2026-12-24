import AppKit
import Foundation
import Markdown
import Testing

@testable import EditorKit

/// Keys typed on a Markdown page: a real editor, shown as its page.
@MainActor
struct PageEditingTests {
    /// Windows the editors sit in: kept, as a view only holds its window weakly.
    private static var windows: [NSWindow] = []

    /// An editor on its page; `‸` in the text is the caret.
    private func page(_ marked: String, width: CGFloat = 900, height: CGFloat = 600) -> CodeEditor {
        _ = NSApplication.shared
        let at = (marked as NSString).range(of: "‸")
        let editor = CodeEditor(
            text: marked.replacingOccurrences(of: "‸", with: ""), url: URL(fileURLWithPath: "/tmp/page.md"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered,
            defer: true)
        window.contentView = editor.view
        Self.windows.append(window)
        editor.view.layoutSubtreeIfNeeded()
        editor.showsPage = true
        window.makeFirstResponder(editor.textView)
        if at.length > 0 { editor.textView.setSelectedRange(NSRange(location: at.location, length: 0)) }
        return editor
    }

    private static let commands: [Character: Selector] = [
        "\n": #selector(NSResponder.insertNewline(_:)), "⏎": #selector(NSResponder.insertLineBreak(_:)),
        "\t": #selector(NSResponder.insertTab(_:)), "⇤": #selector(NSResponder.insertBacktab(_:)),
        "⌫": #selector(NSResponder.deleteBackward(_:)), "⌦": #selector(NSResponder.deleteForward(_:)),
        "⌥": #selector(NSResponder.deleteWordBackward(_:)), "←": #selector(NSResponder.moveLeft(_:)),
        "→": #selector(NSResponder.moveRight(_:)), "↑": #selector(NSResponder.moveUp(_:)),
        "↓": #selector(NSResponder.moveDown(_:)), "⇢": #selector(NSResponder.moveRightAndModifySelection(_:)),
        "⇠": #selector(NSResponder.moveLeftAndModifySelection(_:)), "⇥": #selector(NSResponder.moveToEndOfLine(_:)),
        "»": #selector(NSResponder.moveWordRight(_:)), "«": #selector(NSResponder.moveWordLeft(_:))
    ]

    private func press(_ keys: String, in editor: CodeEditor) {
        for key in keys {
            if let command = Self.commands[key] {
                editor.textView.doCommand(by: command)
            } else {
                editor.textView.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
    }

    private func marked(_ editor: CodeEditor) -> String {
        let at = editor.selectedRange
        let text = (editor.text as NSString).replacingCharacters(in: NSRange(location: NSMaxRange(at), length: 0), with: "‸")
        return at.length == 0 ? text : (text as NSString).replacingCharacters(
            in: NSRange(location: at.location, length: 0), with: "‹")
    }

    /// What typing on the page writes in the file.
    @Test func keysChangeTheMarkdown() {
        let rows: [(start: String, keys: String, end: String)] = [
            // points 6 and 7: marks turn into what they mean, and lists go on by themselves
            ("‸", "# Plan\nWords", "# Plan\n\nWords‸"),
            ("‸", "- one\ntwo\n\nWords", "- one\n- two\n\nWords‸"),
            ("‸", "[] Record\nSend", "- [ ] Record\n- [ ] Send‸"),
            ("‸", "1. one\ntwo\n\tin\n⇤three", "1. one\n2. two\n   1. in\n3. three‸"),
            ("‸", "> said\n\nWords", "> said\n\nWords‸"),
            ("‸", "```let a\nlet b", "```\nlet a\nlet b‸\n```"),
            ("‸", "---Words", "---\n\nWords‸"),
            // styles
            ("‸", "a **b** c", "a **b** c‸"),
            ("on **March 14**‸.", "th", "on **March 14**th‸."),
            ("on **March 14‸**.", "th", "on **March 14th‸**."),
            ("**ab‸**", "⌫⌫c", "c‸"),
            // the caret goes past hidden marks in one step
            ("a‸ **b** c", "→→→x", "a **b** x‸c"),
            ("a **b** c‸", "←←←x", "a x‸**b** c"),
            ("a **b‸** c", "→x", "a **b** x‸c"),
            ("a **b‸** c", "←x", "a x‸**b** c"),
            ("a **b‸** c\n\nd **e** f", "↓x", "a **b** c\n\nd **ex‸** f"),
            ("a **b‸** c", "⇥x", "a **b** cx‸"),
            ("a `b‸` c", "→x", "a `b`x‸ c"),
            ("one **two‸** six", "⇢⇢⌫", "one **two‸**ix"),
            ("one **two‸** six", "⇢⇢⇠⇠⇠⌫", "one **tw‸** six"),
            ("one **two‸** six", "»x", "one **two** sixx‸"),
            ("one **two‸** six", "«x", "one x‸**two** six"),
            ("- one\n- ‸two", "←x", "- onex‸\n- two"),
            ("- one‸\n- two", "→x", "- one\n- x‸two"),
            ("# One\n\n‸two", "↑x", "# x‸One\n\ntwo"),
            // deleting
            ("one\n\ntwo‸", "⌫⌫⌫⌫", "one‸"),
            ("# Plan\n\n‸Words", "⌫", "# Plan‸Words"),
            ("- one\n- ‸two", "⌫", "- one\n\n‸two"),
            ("one two‸", "⌥", "one ‸"),
            ("a [the link](https://a.b)‸ c", "⌥", "a [the ‸](https://a.b) c"),
            ("one‸", "⏎two", "one\\\ntwo‸")
        ]
        for row in rows {
            let editor = page(row.start)
            press(row.keys, in: editor)
            #expect(marked(editor) == row.end, "\(row.start) + \(row.keys)")
        }
    }
}
