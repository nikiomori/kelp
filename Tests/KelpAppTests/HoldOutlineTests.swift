import AppKit
import Testing

@testable import BuiltinBrowser
@testable import KelpKit

/// A tab whose page an agent has is outlined: in front, the outline goes on round its pane, so the tab and the page
/// read as one; behind another tab, round the tab alone. A tab the user has, or with no page, has none.
@MainActor
@Test(arguments: [
    (chosen: "a", holds: ["a": PageHold.acting], drawn: [PageHold.acting: true]),
    ("b", ["a": .waiting], [.waiting: false]), ("a", ["a": .asks, "b": .waiting], [.asks: true, .waiting: false]),
    ("a", [:], [:])
])
func aHeldTabIsOutlinedWithItsPane(chosen: String, holds: [String: PageHold], drawn: [PageHold: Bool]) {
    let app = AppModel(builtins: [])
    let group = GroupView(groupId: "g", themes: app.themes)
    group.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
    group.strip.set(["a", "b"].map { TabStrip.Item(id: $0, title: $0.uppercased(), hold: holds[$0]) }, selected: chosen)
    group.layoutSubtreeIfNeeded()
    let shapes = group.holdShapes()
    // Whether each outline goes round the pane: over most of its height and its width.
    let round = shapes.map { shape in
        let box = shape.path.boundingBox
        return (shape.hold, box.height > group.bounds.height / 2 && box.width > group.bounds.width / 2)
    }
    #expect(Dictionary(round) { first, _ in first } == drawn && round.count == drawn.count)
}

/// The light laps the whole outline: its length is the tab's and the pane's sides, less what the corners round off.
@MainActor @Test func theOutlinesLengthIsItsSides() {
    let tab = NSRect(x: 20, y: 300, width: 100, height: 24), content = NSRect(x: 0, y: 0, width: 400, height: 300)
    let path = HoldOutline.outline(tab: tab, content: content, radius: 0)
    let w = HoldOutline.length(path), inset: CGFloat = 1   // the line is drawn inside by half its width each side
    let sides = 2 * (content.width + content.height) + 2 * tab.height - 4 * 2 * inset   // the tab's top replaces its gap
    #expect(abs(w - sides) < 4)
    let alone = HoldOutline.length(HoldOutline.outline(tab: tab, content: nil, radius: 0))
    #expect(abs(alone - 2 * (tab.width + tab.height - 4 * inset)) < 1)
}

/// The bar's second line starts the agent's step with a capital, as a sentence.
@Test(arguments: [("clicks “Pay”", "Clicks “Pay”"), ("reads the page", "Reads the page"), ("", "")])
func aStepIsASentence(step: String, sentence: String) {
    #expect(BrowserTab.sentence(step) == sentence)
}
