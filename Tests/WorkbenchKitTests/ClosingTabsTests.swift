import Foundation
import Testing

@testable import WorkbenchKit

// Closing a tab goes back to where you were. A capital is a chat or a terminal, where words typed are sent; a small
// letter is a file or a page.

private func uri(_ name: String) -> String { name == name.uppercased() ? "session:\(name)" : "file:///\(name)" }

/// Panes side by side ("A B|x": two chats as tabs, then a file), gone through in the order of `way`.
private func layout(_ panes: String, way: String) throws -> WorkspaceLayout {
    var layout = WorkspaceLayout()
    for pane in panes.split(separator: "|") {
        let gid = layout.newGroup(beside: layout.root?.sessions.last, vertical: true)
        for tab in pane.split(separator: " ") { layout.add(uri(String(tab)), to: gid, select: false) }
    }
    for tab in way.split(separator: " ") { layout.select(try #require(layout.tab(uri: uri(String(tab)))?.id)) }
    return layout
}

/// `front` is what has the keys then, and `shown` what every pane has in front.
@Test(
    arguments: [
        ("A|B|x", "A B x", "x", "B", "A|B"),   // a file opened from the chat on the right
        ("A|B|x", "B A x", "x", "A", "A|B"),   // and from the one on the left
        ("A|B|T", "A B T", "T", "B", "A|B"),   // a terminal
        ("A|x|B", "B x", "x", "B", "A|B"),
        ("A|B|C", "C B A", "A", "B", "B|C"),   // a chat itself
        ("A|B|x y", "A B y", "y", "x", "A|B|x"),   // two files closed one after the other are both of their pane
        ("A|B|x y", "A B x y x", "x", "y", "A|B|y"),
        ("A|B|P x", "A B x", "x", "B", "A|B|P"),   // a chat out of sight beside the file isn't the one you were in
        ("A|B|P x", "A P B x", "x", "B", "A|B|P"),
        ("A|B|T x", "B T x", "x", "T", "A|B|T"),
        ("A B x", "A x", "x", "A", "A"),   // all in one pane
        ("A x B", "A x", "x", "A", "A"),
        ("A B C", "B A C", "C", "A", "A"),
        ("A x y B", "B A x", "x", "y", "y"),
        ("A|B|x", "B x A", "x", "A", "A|B"),   // closed from elsewhere: nothing moves
        ("A|B|x y", "A y B", "y", "B", "A|B|x"),
        ("A|B|P T", "P T A", "T", "A", "A|B|P")
    ])
func closingATabGoesBackToWhereYouWere(panes: String, way: String, close: String, front: String, shown: String)
    throws
{
    var layout = try layout(panes, way: way)
    // As a launch finds it.
    layout = try JSONDecoder().decode(WorkspaceLayout.self, from: JSONEncoder().encode(layout))
    layout.remove(try #require(layout.tab(uri: uri(close))?.id))
    #expect(layout.focusedGroup?.selectedTab?.uri == uri(front))
    let inFront = (layout.root?.sessions ?? []).compactMap { layout.groups[$0]?.selectedTab?.uri }
    #expect(inFront == shown.split(separator: "|").map { uri(String($0)) })
}

/// With no other place gone through, the pane that takes the closed one's room has the keys: not the first of all.
@Test(arguments: [("a", "b"), ("b", "a"), ("c", "d"), ("d", "c")])
func aPaneThatGoesLeavesTheKeysToItsNeighbour(gone: String, next: String) throws {
    let row = { (one: String, two: String) in LayoutNode.split(vertical: true, children: [.pane(one), .pane(two)]) }
    var layout = WorkspaceLayout()
    layout.root = .split(vertical: false, children: [row("a", "b"), row("c", "d")])
    for id in ["a", "b", "c", "d"] {
        layout.groups[id] = GroupModel(id: id, tabs: [TabRef(id: "tab \(id)", uri: "session:\(id)")])
        layout.groups[id]?.selected = "tab \(id)"
    }
    layout.focused = gone
    layout.remove("tab \(gone)")
    #expect(layout.focused == next && layout.groups.count == 3)
    #expect(LayoutNode.pane("a").pane(inPlaceOf: "a") == nil)
}

/// What an agent opens beside you isn't a place you were in, and a tab dragged elsewhere comes back to what you were in.
@Test func onlyWhatYouWentToIsComeBackTo() throws {
    var layout = try layout("A|B", way: "A B")
    let b = try #require(layout.focused)
    let aside = layout.newGroup(beside: b, vertical: true)
    layout.select(layout.add("file:///aside", to: aside).id)
    layout.focused = b   // `showAside` leaves the keys where they are
    layout.remove(try #require(layout.tab(uri: "session:B")?.id))
    #expect(layout.focusedGroup?.selectedTab?.uri == "session:A")
    let dragged = layout.add("session:C", to: aside, select: false)
    layout.split(dragged.id, from: aside, vertical: false, before: false)
    #expect(layout.focusedGroup?.selectedTab == dragged)
    layout.remove(dragged.id)
    #expect(layout.focusedGroup?.selectedTab?.uri == "session:A")
}
