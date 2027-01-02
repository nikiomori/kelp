import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

extension OneAtATime {
    /// A tab opened or closed in a pane leaves the panes where they stand: building them again moved every pane into new
    /// split views, and AppKit kept what each view had worked out from its old parents (thousands of entries an hour).
    /// A pane that comes or goes builds them again.
    @Test func aTabOpenedOrClosedLeavesThePanesInPlace() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n", "c.txt": "c\n"])
        defer { rig.done() }
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.arrangedByHand()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = area.view
        area.open(TabURI.file(rig.repo + "/a.txt"))
        area.open(TabURI.file(rig.repo + "/b.txt"), split: .right)
        let split = try #require(area.view.subviews.first as? NSSplitView)
        area.open(TabURI.file(rig.repo + "/c.txt"))
        #expect(area.view.subviews.first === split)
        #expect(area.layout.focusedGroup?.selectedTab?.uri == TabURI.file(rig.repo + "/c.txt"))
        await area.closeTabAsking(try #require(area.layout.focusedGroup?.selectedTab?.id), remember: true)
        #expect(area.layout.focusedGroup?.selectedTab?.uri != TabURI.file(rig.repo + "/c.txt"))
        #expect(area.view.subviews.first === split)
        #expect(area.layout.root?.sessions.count == 2)
    }
}
