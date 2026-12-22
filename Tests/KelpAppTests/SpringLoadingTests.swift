import AppKit
import Core
import Testing
import WorkbenchKit

@testable import KelpKit

// A file held over a tab or an agent's sidebar row brings it forward (macOS's spring-loading), and the drop goes into it.

/// A drag at `location` in its window: of a file from Finder, or of what `type` says.
final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingLocation: NSPoint
    let draggingSourceOperationMask: NSDragOperation
    @MainActor init(
        at location: NSPoint = .zero, _ type: NSPasteboard.PasteboardType = .fileURL, _ text: String = "",
        _ operation: NSDragOperation = .copy
    ) {
        draggingLocation = location
        draggingSourceOperationMask = operation
        if type == .fileURL {
            draggingPasteboard.writeObjects([URL(fileURLWithPath: "/tmp/kelp-shot.png") as NSURL])
        } else {
            draggingPasteboard.setString(text, forType: type)
        }
    }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    private(set) var resets = 0
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() { resets += 1 }
}

/// A tab's content that notes a drop, taking files or not.
private final class Pane: NSView {
    var dropped = false
    init(takesFiles: Bool) {
        super.init(frame: .zero)
        if takesFiles { registerForDraggedTypes([.fileURL]) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropped = true
        return true
    }
}

/// A file held over a tab springs it forward, unless it's in front already. While the file is over it the tab shows
/// the drop's look, and a drop on it goes to its group, saying whether the tab is in front.
@MainActor @Test(arguments: [(tab: 0, springs: false, inFront: true), (1, true, false)])
func aFileHeldOverATabBringsItForward(tab: Int, springs: Bool, inFront: Bool) {
    let strip = TabStrip()
    strip.set(["a", "b"].map { TabStrip.Item(id: $0, title: $0, toolTip: nil) }, selected: "a")
    var picked: [String] = [], dropped: [Bool] = []
    strip.onSelect = { picked.append($0) }
    strip.onDropFile = { _, front in
        dropped.append(front)
        return true
    }
    let button = strip.buttons[tab], drag = FileDrag()
    #expect(button.registeredDraggedTypes.contains(.fileURL))
    #expect(button.springLoadingEntered(drag) == (springs ? .enabled : .disabled))
    #expect(button.draggingEntered(drag) == .copy)
    #expect(button.dropHint.superview === button && !button.dropHint.isHidden)
    button.springLoadingActivated(true, draggingInfo: drag)
    #expect(picked == [button.item?.id])
    #expect(button.performDragOperation(drag) && dropped == [inFront])
}

/// A tab dragged along its own strip takes the place of the tab it is held over, wherever on that one the pointer is. One
/// from another pane goes to the nearer side of it.
@MainActor
@Test(
    arguments: [
        (tab: "a", over: 1, part: 0.1, gap: 2), ("a", 1, 0.9, 2), ("a", 2, 0.1, 3), ("c", 1, 0.9, 1), ("c", 1, 0.1, 1),
        ("c", 0, 0.9, 0), ("b", 1, 0.1, 1), ("b", 1, 0.9, 1), ("other", 1, 0.1, 1), ("other", 1, 0.9, 2)
    ])
func aTabDraggedOverAnotherTakesItsPlace(tab: String, over: Int, part: CGFloat, gap: Int) {
    let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 800, height: 40))
    strip.set(["a", "b", "c"].map { TabStrip.Item(id: $0, title: $0, toolTip: nil) }, selected: "a")
    strip.layoutSubtreeIfNeeded()
    var gaps: [Int] = []
    strip.onDropTab = { _, index in gaps.append(index) }
    let button = strip.buttons[over]
    let point = button.convert(NSPoint(x: button.bounds.width * part, y: button.bounds.midY), to: nil)
    let drag = FileDrag(at: point, .kelpTab, tab, .move)
    #expect(strip.draggingUpdated(drag) == .move)
    #expect(strip.performDragOperation(drag) && gaps == [gap])
}

/// A file dropped on the tab in front lands as on its pane: the pane's own drop when it takes files (an agent types the
/// path), else the group's, where it opens. On a tab behind, it lands on the group, as before.
@MainActor
@Test(
    arguments: [
        (inFront: true, takes: true, onPane: true), (true, false, false), (false, true, false)
    ])
func aFileDroppedOnATabLandsOnItsPaneOnlyInFront(inFront: Bool, takes: Bool, onPane: Bool) {
    let app = AppModel(builtins: [])
    let group = GroupView(groupId: "g", themes: app.themes), pane = Pane(takesFiles: takes)
    group.show(pane)
    var opened: [URL] = []
    group.onDropFiles = { opened += $0 }
    #expect(group.strip.onDropFile?(FileDrag(), inFront) == true)
    #expect(pane.dropped == onPane)
    #expect(opened.map(\.path) == (onPane ? [] : ["/tmp/kelp-shot.png"]))
}

/// The group an agent's sidebar row drops into: the one with that agent's tab in front, none while another tab is.
@MainActor @Test func anAgentsRowDropsIntoTheGroupWithItsTabInFront() throws {
    let app = AppModel(builtins: [])
    let area = EditorArea(app: app, workspaceId: "spring-test")
    let file = area.layout.add(TabURI.file("/tmp/a.txt")), chat = area.layout.add(TabURI.session("s"))
    let gid = try #require(area.layout.group(of: chat.id))
    let group = GroupView(groupId: gid, themes: app.themes)
    area.groupViews[gid] = group
    for (front, expected) in [(file.id, nil), (chat.id, group)] as [(String, GroupView?)] {
        area.layout.groups[gid]?.selected = front
        #expect(area.front(session: "s") === expected)
    }
}

private let project = Repo(id: "r", name: "Atlas", path: "/tmp/kelp-spring-atlas")
private let screen = Worktree(id: "w", repoId: "r", branch: "main", path: project.path)
private let chat = Session(
    id: "c", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .idle, title: "Fix login")

extension OneAtATime {
    /// A file held over an agent's row springs it open, as a click on the row does; a project's row doesn't spring. A
    /// move to another row starts the wait again.
    @Test(arguments: [(row: "agent", springs: true), ("project", false)])
    func aFileHeldOverAnAgentsRowOpensIt(row: String, springs: Bool) throws {
        try withSidebar(repos: [project], worktrees: [screen], sessions: [chat]) { vc, list in
            let o = try #require(list as? SidebarOutline)
            let index = try #require(
                (0..<o.numberOfRows).first { i in
                    let kind = (o.item(atRow: i) as? SidebarController.Node)?.kind
                    return row == "agent" ? kind == .agent("c") : kind == .project("r")
                })
            let rect = o.rect(ofRow: index)
            let drag = FileDrag(at: o.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
            #expect(o.springLoadingEntered(drag) == (springs ? .enabled : .disabled))
            let resets = springs ? 1 : 0   // the wait starts over on reaching an agent's row, not again on it
            #expect(drag.resets == resets)
            #expect(o.springLoadingUpdated(drag) == (springs ? .enabled : .disabled) && drag.resets == resets)
            vc.syncing = true   // only the row is picked: what a picked row opens is a click's
            defer { vc.syncing = false }
            o.deselectAll(nil)
            o.springLoadingActivated(true, draggingInfo: drag)
            #expect(o.selectedRowIndexes == (springs ? [index] : []))
        }
    }
}
