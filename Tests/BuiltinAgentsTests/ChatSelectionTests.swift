import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// What a selection across an answer's texts takes, and which texts there are.

private let answer = ChatMarkdown.blocks(
    """
    ## Uploads

    The **failed** file goes back.

    - One
    - Two

    ```swift
    retry()
    ```

    | Try | Wait |
    |---|---|
    | 1 | 2 s |

    > Four is better.
    """)

@Test func theTextsOfAnAnswer() {
    #expect(
        ChatMarkdown.texts(answer) { _ in false } == [
            "Uploads", "The failed file goes back.", "One", "Two", "retry()", "Try", "Wait", "1", "2 s",
            "Four is better."
        ])
    // A picture that is drawn has no words to select.
    let picture = ChatMarkdown.blocks("![A chart](a.png)")
    #expect(ChatMarkdown.texts(picture) { _ in false } == ["A chart"])
    #expect(ChatMarkdown.texts(picture) { $0 == "a.png" }.isEmpty)
}

@Test(arguments: [
    (ChatTextSpot(text: 0, offset: 3), ChatTextSpot(text: 1, offset: 10), "oads\n\nThe failed"),
    (.init(text: 1, offset: 16), .init(text: 3, offset: 2), "goes back.\n\n• One\n• Tw"),
    (.init(text: 2, offset: 1), .init(text: 3, offset: 3), "ne\n• Two"),
    (.init(text: 4, offset: 0), .init(text: 8, offset: 1), "retry()\n\nTry\tWait\n1\t2"),
    (.init(text: 8, offset: 0), .init(text: 9, offset: 4), "2 s\n\nFour"),
    // Nothing of the text it ends at the start of.
    (.init(text: 0, offset: 0), .init(text: 1, offset: 0), "Uploads")
])
func whatIsCopied(from: ChatTextSpot, to: ChatTextSpot, copied: String) {
    #expect(ChatMarkdown.plain(answer, from: from, to: to) { _ in false } == copied)
}

private final class Page: NSView {
    /// Runs each time the view at a point is looked for.
    var onHit: (() -> Void)?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        onHit?()
        return super.hitTest(point)
    }
}

/// An answer's texts under each other in a window that is never shown. SwiftUI makes these fields only in a program
/// linked as Kelp is, which the tests' isn't.
@MainActor private func page(_ blocks: [ChatMarkdown.Block]) -> (NSWindow, Page, ChatSelectionView, [NSTextField]) {
    let frame = NSRect(x: 0, y: 0, width: 400, height: 500), host = Page(frame: frame)
    let (area, fields) = put(blocks, in: host, frame)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = host
    return (window, host, area, fields)
}

@MainActor private func put(
    _ blocks: [ChatMarkdown.Block], in host: NSView, _ frame: NSRect
) -> (ChatSelectionView, [NSTextField]) {
    let area = ChatSelectionView(frame: frame)
    host.addSubview(area)
    area.show(blocks, [])
    let fields = ChatMarkdown.texts(blocks) { _ in false }.enumerated().map { row, text in
        let field = NSTextField(wrappingLabelWithString: text)
        field.frame = NSRect(x: 20, y: frame.minY + 20 + CGFloat(row) * 30, width: 360, height: 20)
        host.addSubview(field)
        return field
    }
    return (area, fields)
}
@MainActor private func left(_ field: NSTextField) -> NSPoint {
    field.convert(NSPoint(x: 3, y: field.bounds.midY), to: nil)
}

@Test @MainActor func aDragGoesOnThroughTheAnswer() throws {
    let (window, host, area, all) = page(answer)
    let first = try #require(all.first { $0.stringValue == "Uploads" })
    let code = try #require(all.first { $0.stringValue == "retry()" })
    #expect(ChatSelectionView.field(of: first) === first && ChatSelectionView.field(of: host) == nil)
    #expect(ChatDrag(on: host, at: left(first), in: host) == nil)
    let drag = try #require(ChatDrag(on: first, at: left(first), in: host))
    drag.end()
    let from = try #require(area.spot(at: left(first))), to = try #require(area.spot(at: left(code)))
    #expect(from == ChatTextSpot(text: 0, offset: 0) && to == ChatTextSpot(text: 4, offset: 0))
    area.select(from: to, to: from)   // upwards is the same
    #expect(area.text == "Uploads\n\nThe failed file goes back.\n\n• One\n• Two")
    #expect(area.isSelected(at: left(first)) && !area.isSelected(at: left(code)))
    // Under the last text is its end.
    #expect(area.spot(at: NSPoint(x: 30, y: 1)) == ChatTextSpot(text: 9, offset: 15))
    // More words under it leave the selection; another answer doesn't.
    area.show(answer + ChatMarkdown.blocks("More."), [])
    #expect(!area.text.isEmpty)
    area.show(ChatMarkdown.blocks("Another."), [])
    #expect(area.text.isEmpty)
    window.close()
}

/// A drag selects in the answer it began in, whatever stands over that one in the chat.
@Test @MainActor func aDragSelectsInItsOwnAnswer() throws {
    let (window, host, above, _) = page(ChatMarkdown.blocks("One\n\nTwo\n\nThree"))
    above.frame.size.height = 200
    let frame = NSRect(x: 0, y: 200, width: 400, height: 200)
    let (area, all) = put(ChatMarkdown.blocks("Four\n\nFive\n\nSix"), in: host, frame)
    #expect(ChatDrag.area(at: left(all[0]), in: host) === area)
    try #require(ChatDrag(on: all[0], at: left(all[0]), in: host)).end()
    area.select(from: try #require(area.spot(at: left(all[0]))), to: try #require(area.spot(at: left(all[2]))))
    #expect(area.text == "Four\n\nFive")
    window.close()
}

/// A right-click on what is selected in one text is about those words, and beside them it isn't.
@Test @MainActor func aClickOnSelectedWordsKnowsThem() throws {
    let (window, _, _, all) = page(ChatMarkdown.blocks("Tried again after 4 seconds"))
    let field = all[0]
    field.selectText(nil)
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.setSelectedRange((editor.string as NSString).range(of: "Tried again"))
    func words(at x: CGFloat) -> String? {
        ChatHost.selected(in: editor, at: editor.convert(NSPoint(x: x, y: editor.bounds.midY), to: nil))
    }
    #expect(words(at: 10) == "Tried again" && words(at: 300) == nil)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    #expect(words(at: 10) == nil)
    window.close()
}

/// A right-click on a link knows it, and its menu has what can be done with a page or with a file.
@Test @MainActor func aClickOnALinkKnowsIt() throws {
    let (window, _, _, all) = page(ChatMarkdown.blocks("See the page first")), field = all[0]
    let words = NSMutableAttributedString(attributedString: field.attributedStringValue)
    let link = try #require(URL(string: "https://example.com/queue"))
    words.addAttribute(.link, value: link, range: NSRange(location: 4, length: 8))
    field.attributedStringValue = words
    /// The one where the first `letters` of its words end.
    func found(after letters: Int) -> URL? {
        let x = words.attributedSubstring(from: NSRange(location: 0, length: letters)).size().width
        return ChatSelectionView.link(in: field, at: field.convert(NSPoint(x: x, y: 8), to: nil))
    }
    #expect(found(after: 2) == nil && found(after: 8) == link && found(after: 16) == nil)
    #expect(ChatSelectionView.link(in: field, at: field.convert(NSPoint(x: 350, y: 8), to: nil)) == nil)
    window.close()
    let model = ChatModel(id: "a", app: BareApp().app)
    #expect(model.menu(for: link).items.map(\.title) == ["Open Link", "Copy Link"])
    #expect(model.menu(for: URL(filePath: "/p/a.swift")).items.map(\.title) == ["Open", "Copy Path"])
}

/// The chat asks that while AppKit looks for the view under the pointer. An answer that looks for it again asks the
/// chat again: a right-click on words went round until Kelp ended.
@Test @MainActor func aClickOnWordsIsAnsweredAtOnce() throws {
    let (window, host, _, all) = page(ChatMarkdown.blocks("Tried again after 4 seconds"))
    all[0].selectText(nil)
    let editor = try #require(all[0].currentEditor() as? NSTextView), point = left(all[0])
    var asked = 0, words: String?
    host.onHit = {
        asked += 1
        if asked < 9 { words = ChatHost.selected(in: editor, at: point) }
    }
    #expect(host.hitTest(point) === editor && asked == 1 && words == editor.string)
    window.close()
}

/// Fields that aren't those of the answer's words select nothing across it: each has its own words, as before.
@Test @MainActor func otherFieldsAreLeftAlone() throws {
    let (window, host, area, all) = page(answer)
    all[1].stringValue = "Something else"
    let point = all[0].convert(NSPoint(x: 3, y: 5), to: nil)
    try #require(ChatDrag(on: all[0], at: point, in: host)).end()
    #expect(area.spot(at: point) == nil)
    window.close()
}
