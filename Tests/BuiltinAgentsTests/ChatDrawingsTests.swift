import AppKit
import Core
import EditorKit
import Network
import SwiftUI
import TestSupport
import Testing
import os

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private let formulas: [(text: String, among: [String], alone: [String])] = [
    ("$$a_1 * b$$", [], ["a_1 * b"]),
    ("```math\n\\frac{1}{2}\n```", [], ["\\frac{1}{2}"]),
    ("After $n$ and **$m_1$**", ["$n$", "$m_1$"], []),
    ("> $$x$$", [], ["x"]),
    ("| $x$ |\n| --- |\n| $y$ |", ["$x$", "$y$"], []),
    ("It costs $5 or $6 in $HOME/$USER, ${A}/${B} or $A_$_B", [], []),
    ("`$x$`", [], []),
    ("After $\u{E000}0\u{E001}$ it", ["$0\u{E001}$"], []),   // the sign a formula's place has, written in one
    ("```\n$x$\n```", [], [])
]

/// The formulas an answer has: one alone is a block, one among words stays in them, and money and the shell's names are
/// words.
@Test(arguments: formulas)
func anAnswersFormulas(text: String, among: [String], alone: [String]) {
    let blocks = ChatMarkdown.blocks(text)
    var found: [String] = []
    for text in blocks.flatMap(\.texts) {
        for run in text.runs where run[ChatFormula.self] != nil { found.append(String(text[run.range].characters)) }
    }
    #expect(found == among)
    func maths(_ blocks: [ChatMarkdown.Block]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .code(let tex, "math"): [tex]
            case .quote(let inside, _): maths(inside)
            default: []
            }
        }
    }
    #expect(maths(blocks) == alone)
    #expect(!ChatMarkdown.source(blocks).contains("\u{E000}"))
}

@Test func formulasAreCopiedAsTheirSource() {
    let text = "After $n_1$ it waits."
    #expect(ChatMarkdown.source(ChatMarkdown.blocks(text)) == text)
}

/// A selection over a drawn diagram takes its source with it, and one that ends before it doesn't.
@Test(arguments: [(1, "One\n\n```mermaid\nA\n```\n\nTwo"), (0, "One")])
func aSelectionOverADrawingTakesItsSource(last: Int, copied: String) {
    let blocks = ChatMarkdown.blocks("One\n\n```mermaid\nA\n```\n\nTwo")
    let shown: (String) -> Bool = { $0 == "A" }
    #expect(ChatMarkdown.texts(blocks, shown: shown) == ["One", "Two"])
    #expect(
        ChatMarkdown.plain(blocks, from: .init(text: 0, offset: 0), to: .init(text: last, offset: 3), shown: shown)
            == copied)
}

extension OneAtATime {
    /// A diagram and a formula are drawn in the words' colour alone, every one that was asked for at once; one that is
    /// written wrong isn't.
    @MainActor @Test func diagramsAndFormulasAreDrawnInTheWordsColour() async throws {
        _ = NSApplication.shared
        let drawings = ChatDrawings(), look = ChatDrawings.look(on: .white, dark: false)
        let good = [
            ("flowchart LR\n  A -- no --> B", "mermaid"), ("pie\n  \"One\" : 40\n  \"Two\" : 25", "mermaid"),
            ("gantt\n  dateFormat YYYY-MM-DD\n  Check :crit, 2026-01-01, 3d", "mermaid"), ("\\frac{a}{2}", "math")
        ]
        let bad = [("flowchart LR\n  A --> --> B", "mermaid"), ("\\frac{a", "math")]
        let word = ChatDrawings.Key(source: "$\\frac{1}{2}$", look: look)
        drawings.want([word])
        drawings.want((good + bad).map { ChatDrawings.key($0.0, $0.1, look) })
        #expect(try await waitFor(30) { drawings.made.count == good.count + bad.count + 1 })
        for (text, language) in good {
            let picture = try #require(drawings.picture(text, language, look, ""), "\(text)")
            #expect(try mostColour(in: picture.image) < 0.06, "\(text)")
            #expect(drawings.picture(text, language, look, String(text.prefix(4))) == nil)   // find shows the source
        }
        for (text, language) in bad { #expect(drawings.picture(text, language, look, "") == nil) }
        guard case .picture(let picture)? = drawings.made[word] else { throw Missing() }
        #expect(picture.drop > 2 && picture.drop < picture.size.height / 2)
    }

    /// What an agent wrote, maybe with words it read somewhere, reaches nothing as it is drawn.
    @MainActor
    @Test(arguments: [
        "flowchart LR\n  A[\"<img src='http://HOST/label'>\"] --> B",
        "flowchart LR\n  A@{ img: \"http://HOST/node\", label: \"One\", w: 60, h: 60 } --> B",
        "%%{init: {\"themeCSS\": \"@import url(http://HOST/css);\"}}%%\nflowchart LR\n  A --> B"
    ]) func aDrawingReachesNothing(source: String) async throws {
        _ = NSApplication.shared
        let asked = OSAllocatedUnfairLock(initialState: 0), server = try NWListener(using: .tcp, on: .any)
        server.newConnectionHandler = {
            asked.withLock { $0 += 1 }
            $0.cancel()
        }
        server.start(queue: .global())
        defer { server.cancel() }
        #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
        let host = "127.0.0.1:\(try #require(server.port).rawValue)"
        let drawings = ChatDrawings(), look = ChatDrawings.look(on: .white, dark: false)
        let last = ChatDrawings.key("\\frac{1}{2}", "math", look)
        drawings.want([ChatDrawings.key(source.replacing("HOST", with: host), "mermaid", look)])
        #expect(try await waitFor(30) { drawings.made.count == 1 })
        drawings.want([last])   // a moment more, and formulas have their letters all the same
        #expect(try await waitFor(30) { drawings.picture(last) != nil })
        #expect(asked.withLock(\.self) == 0)
    }

    /// In another size or other colours a drawing stays as it was until it is drawn anew, and of the sizes gone through
    /// only the last is drawn.
    @MainActor @Test func aDrawingStaysUntilTheNewOneIsThere() async throws {
        _ = NSApplication.shared
        let drawings = ChatDrawings(), tex = "\\frac{1}{2}"
        func look(_ size: CGFloat) -> ChatDrawings.Look {
            var look = ChatDrawings.look(on: .white, dark: false)
            look.size = size
            return look
        }
        func key(_ size: CGFloat) -> ChatDrawings.Key { ChatDrawings.key(tex, "math", look(size)) }
        #expect(drawings.isComing(key(15), tex, in: "a") && drawings.picture(key(15)) == nil)
        drawings.want([key(15)])
        #expect(try await waitFor(30) { drawings.made.count == 1 })
        let first = try #require(drawings.picture(key(15)))
        for size in 16...20 {
            drawings.want([key(CGFloat(size))])
            #expect(drawings.picture(key(CGFloat(size)))?.image === first.image)
            #expect(drawings.picture(tex, "math", look(CGFloat(size)), "") != nil)
        }
        #expect(try await waitFor(30) { drawings.made[key(20)] != nil })
        #expect(drawings.made.count <= 3 && drawings.made[key(18)] == nil)
        #expect(try #require(drawings.picture(key(20))).size.height > first.size.height)
    }

    /// The answer that comes in the place of the words being written shows a diagram's source on, where that was read.
    @MainActor @Test func whatWasReadStaysUntilItIsDrawn() {
        let drawings = ChatDrawings(), look = ChatDrawings.look(on: .white, dark: false)
        let key = ChatDrawings.key("flowchart LR\n  A --> B", "mermaid", look)
        drawings.reads("flowchart LR\n  A --", in: "a")
        #expect(!drawings.isComing(key, "flowchart LR\n  A --> B", in: "a"))
        #expect(drawings.isComing(key, "flowchart LR\n  A --> B", in: "b"))
        #expect(drawings.isComing(key, "pie", in: "a"))
    }

    /// However many are drawn after it, one on screen stays. One that couldn't be drawn is tried again when it is shown
    /// again, as words from the start.
    @MainActor @Test func whatIsShownIsKept() async throws {
        _ = NSApplication.shared
        let drawings = ChatDrawings(), look = ChatDrawings.look(on: .white, dark: false)
        let keys = (0..<330).map { ChatDrawings.key("x_{\($0)}", "math", look) }
        let wrong = ChatDrawings.key("\\frac{a", "math", look)
        var shown: ChatDrawings.Shown? = drawings.shows([keys[0], wrong])
        drawings.want([wrong] + keys)
        #expect(try await waitFor(60) { !drawings.made.isEmpty })
        #expect(drawings.made.count == 300 && drawings.picture(keys[0]) != nil && drawings.picture(keys[1]) == nil)
        guard case .failed? = drawings.made[wrong] else { throw Missing() }
        withExtendedLifetime(shown) {}
        shown = nil
        #expect(drawings.made[wrong] == nil && !drawings.isComing(wrong, "\\frac{a", in: "a"))
        drawings.want([wrong])
        #expect(try await waitFor(30) { drawings.made[wrong] != nil })
    }

    /// The one still being written shows its source.
    @MainActor @Test func aDiagramIsDrawnOnceItIsWritten() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        let text = "Look:\n\n```mermaid\nflowchart TD\n  A --> B\n  B --> C\n  C --> D\n```"
        let blocks = ChatMarkdown.blocks(text)
        func view(isWritten: Bool) -> AnyView {
            AnyView(
                AnswerText(
                    turn: "a", blocks: blocks, code: .orange, needle: "", model: model, isWritten: isWritten
                ).frame(width: 500))
        }
        let host = NSHostingView(rootView: view(isWritten: true))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 600), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let drawings = app.part { ChatDrawings() }
        #expect(try await waitFor(30) { drawings.made.count == 1 })
        let source = host.fittingSize.height
        host.rootView = view(isWritten: false)
        #expect(try await waitFor { host.fittingSize.height > source + 100 })
    }
}

private struct Missing: Error {}

/// How far the most colourful point is from grey.
private func mostColour(in image: NSImage) throws -> CGFloat {
    let picture = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    var most: CGFloat = 0
    for x in stride(from: 0, to: picture.pixelsWide, by: 2) {
        for y in stride(from: 0, to: picture.pixelsHigh, by: 2) {
            guard let c = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            let parts = [c.redComponent, c.greenComponent, c.blueComponent]
            most = max(most, (parts.max() ?? 0) - (parts.min() ?? 0))
        }
    }
    return most
}
