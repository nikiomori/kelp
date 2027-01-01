import AppKit
import Foundation
import Testing

@testable import AppTestKit
@testable import EditorKit

/// Windows the editors sit in for a test: kept, as a view only holds its window weakly.
@MainActor private enum Held { static var windows: [NSWindow] = [] }

/// After an edit in a text parsed on the main thread, only what the parse changed and the edited lines are colored
/// again: the colors come out as a whole recolor would make them, for less.
extension OneAtATime {
    private func editor(_ text: String, _ name: String) -> CodeEditor {
        _ = NSApplication.shared
        let e = CodeEditor(text: text, url: URL(fileURLWithPath: "/tmp/" + name))
        e.highlighter?.bracketColors = [.systemRed, .systemGreen, .systemBlue]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = e.view
        Held.windows.append(window)
        e.colored = nil
        e.colorVisible()
        return e
    }

    private func drained() async { await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } } }

    /// The color of each character colored, by its index.
    private func colors(_ e: CodeEditor) -> [Int: String] {
        guard let lm = e.textView.layoutManager, let all = e.colored else { return [:] }
        var out: [Int: String] = [:]
        for at in all.location..<NSMaxRange(all) {
            let color = lm.temporaryAttribute(.foregroundColor, atCharacterIndex: at, effectiveRange: nil)
            out[at] = (color as? NSColor)?.description ?? "none"
        }
        return out
    }

    @Test func anEditColorsWhatAWholeRecolorWould() async throws {
        let swift = (0..<60).map {
            "func f\($0)(a: Int) -> Int {\n    let name = \"v\($0)\" // note\n    return a\n}\n"
        }
        .joined()
        let markdown =
            "# Notes\n\nSome text.\n\n```js\nconst a = 1;\nconst b = 2;\nconst c = 3;\n```\n\nMore text.\n"
        for (text, name, find, replace) in [
            (swift, "x.swift", "name = ", "naxme = "),   // inside a word
            (swift, "c.swift", "func f3(", "/*func f3("),   // a comment that runs on
            (swift, "s.swift", "return a\n}\nfunc f5", "return \"a\n}\nfunc f5"),   // a string left open
            (swift, "b.swift", "return a\n}\nfunc f2", "return a\nfunc f2"),   // a closing brace gone
            (swift, "p.swift", "func f4(", "func n() {\n}\nfunc f4("),   // lines put in
            (markdown, "m.md", "const b = 2;", "const b = \"2;")   // a string in a fenced block runs to its end
        ] {
            let e = editor(text, name)
            e.textView.replace([(e.textView.string as NSString).range(of: find)], with: [replace])
            await drained()
            let followed = colors(e)
            e.colored = nil
            e.colorVisible()
            let whole = colors(e)
            let both = Set(followed.keys).intersection(whole.keys)
            #expect(!whole.isEmpty && both.count == whole.count, "\(name): \(both.count) of \(whole.count) compared")
            let differ = both.sorted().filter { followed[$0] != whole[$0] }
            #expect(
                differ.isEmpty,
                "\(name): \(differ.prefix(5).map { "\($0) \(followed[$0] ?? "") / \(whole[$0] ?? "")" })")
        }
    }

    /// A key typed inside a word colors its line again, not the three screens around it.
    @Test func aKeyInAWordColorsItsLineAgain() async throws {
        let text = (0..<200).map { "func f\($0)(a: Int) -> Int { return a + \($0) }\n" }.joined()
        let e = editor(text, "k.swift")
        let h = try #require(e.highlighter)
        let all = try #require(e.colored).length, before = h.coloredCharacters
        e.textView.replace(
            [NSRange(location: (text as NSString).range(of: "f3(").location + 1, length: 0)], with: ["x"])
        await drained()
        #expect(e.colored != nil)
        #expect(h.coloredCharacters - before < all / 10, "\(h.coloredCharacters - before) of \(all)")
    }
}
