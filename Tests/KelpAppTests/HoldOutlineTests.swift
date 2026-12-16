import AppKit
import Testing

@testable import BuiltinBrowser
@testable import KelpKit

/// The page an agent has in the chosen tab is edged round its pane; a page behind another tab, the user's, or a tab
/// with no page has none.
@MainActor
@Test(arguments: [
    (chosen: "a", holds: ["a": PageHold.acting], drawn: PageHold?.some(.acting)), ("b", ["a": .waiting], nil),
    ("a", ["a": .asks, "b": .waiting], .asks), ("a", [:], nil)
])
func theChosenPageIsEdgedRoundItsPane(chosen: String, holds: [String: PageHold], drawn: PageHold?) {
    let app = AppModel(builtins: [])
    let group = GroupView(groupId: "g", themes: app.themes)
    group.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
    group.strip.set(["a", "b"].map { TabStrip.Item(id: $0, title: $0.uppercased(), hold: holds[$0]) }, selected: chosen)
    group.layoutSubtreeIfNeeded()
    let shape = group.holdShape()
    #expect(shape?.hold == drawn)
    // Round the pane's content: under the strip, over nearly all its width and height.
    let box = shape?.path.boundingBox ?? .zero
    #expect(shape == nil || (box.width > 590 && box.height > group.bounds.height - group.strip.frame.height - 4))
}

/// The light laps the whole edge: its length is the content's sides, inside it, less what the corners round off.
@MainActor @Test func theEdgesLengthIsItsSides() {
    let content = NSRect(x: 0, y: 0, width: 400, height: 300), inset = HoldOutline.inset
    let length = HoldOutline.length(HoldOutline.edge(content, radius: 0))
    #expect(abs(length - 2 * (content.width + content.height - 4 * inset)) < 1)
    let top = HoldOutline.edge(content).currentPoint   // it starts, and a still light stands, at the top left
    #expect(top.y == content.maxY - inset && top.x < content.midX)
}

/// The bar's second line starts the agent's step with a capital, as a sentence.
@Test(arguments: [("clicks “Pay”", "Clicks “Pay”"), ("reads the page", "Reads the page"), ("", "")])
func aStepIsASentence(step: String, sentence: String) {
    #expect(BrowserTab.sentence(step) == sentence)
}
