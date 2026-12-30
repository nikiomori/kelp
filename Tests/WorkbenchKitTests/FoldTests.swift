import Foundation
import Testing

@testable import WorkbenchKit

// Beside a web page the panes are one, which holds all their tabs. Once the page is gone they are back.

/// Two chats side by side, and a pane with a file and a page, the page in front. The first chat has the focus.
private func panes() -> (layout: WorkspaceLayout, tabs: [String: TabRef]) {
    var layout = WorkspaceLayout()
    let one = layout.add("session:one"), two = layout.add("session:two")
    let file = layout.add("file:///plan"), page = layout.add("https://example.com")
    layout.tile([one.id, two.id])
    layout.select(page.id)
    layout.select(one.id)
    layout.sizes = ["0": [0.2, 0.5, 0.3]]
    return (layout, ["one": one, "two": two, "file": file, "page": page])
}
private func fold(_ layout: inout WorkspaceLayout) {
    var all = layout
    all.unfold()
    layout.fold(from: all)
}

@Test func foldedPanesAreOneAndComeBackAsTheyWere() throws {
    var (layout, tabs) = panes()
    let before = layout, chats = Set([tabs["one"], tabs["two"]].compactMap { $0?.id })
    #expect(Set(layout.alone.map(\.id)) == chats)
    fold(&layout)
    #expect(layout.root?.sessions.count == 1 && layout.focusedGroup?.tabs.count == 4)
    #expect(Set(layout.alone.map(\.id)) == chats)   // each has a pane to itself where there's room
    #expect(layout.focusedGroup?.selected == tabs["one"]?.id)
    let once = layout
    fold(&layout)
    #expect(layout == once)   // the same pane: what it shows isn't built anew
    // As a launch finds it.
    layout = try JSONDecoder().decode(WorkspaceLayout.self, from: JSONEncoder().encode(layout))
    layout.unfold()
    #expect(layout == before)
    layout.unfold()
    #expect(layout == before)
}

/// What the user did meanwhile stays done: the tab chosen last has the focus in its own pane, one that closed is gone
/// with its pane, a new one stands beside the chat it came to, and a page is where it went.
@Test func whatChangedWhileFoldedStaysChanged() throws {
    var (layout, tabs) = panes()
    let one = try #require(tabs["one"]), two = try #require(tabs["two"]), file = try #require(tabs["file"])
    let page = try #require(tabs["page"])
    fold(&layout)
    layout.select(one.id)
    let new = layout.add("session:three", select: false)
    layout.replace("https://example.com", with: "https://example.com/next")
    layout.remove(two.id)
    fold(&layout)
    layout.unfold()
    #expect(layout.root?.sessions.count == 2 && layout.focusedGroup?.selected == one.id)
    #expect(layout.group(of: new.id) == layout.group(of: one.id))
    let beside = try #require(layout.group(of: page.id))
    #expect(layout.groups[beside]?.selected == page.id && layout.group(of: file.id) == beside)
    #expect(layout.tab(uri: "https://example.com/next")?.id == page.id)
}

/// A single pane has nothing to come back to.
@Test func onePaneFoldsIntoItself() {
    var layout = WorkspaceLayout()
    layout.add("session:one")
    layout.add("file:///plan")
    let before = layout
    fold(&layout)
    #expect(layout == before && layout.folded == nil)
}

/// A template saved beside a web page has every pane.
@Test func aTemplateOfFoldedPanesHasThemAll() {
    var layout = panes().layout
    fold(&layout)
    let place = LayoutTemplate.Place(workspace: "a", folder: "/tmp")
    let saved = LayoutTemplate(name: "All", from: layout, in: place, ownWindow: false) { _ in "agent:claude" }.layout
    #expect(saved.root?.sessions.count == 3 && saved.sizes == ["0": [0.2, 0.5, 0.3]])
}
