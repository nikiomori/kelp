import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import KelpKit

// What is typed goes to an agent, so the keys are where you look: a tab that goes gives them back to where you were.

/// A tab to type in.
@MainActor private final class Typed: TabContent {
    let uri: String, text = NSTextView()
    var view: NSView { text }
    var title: String { uri }
    var icon: NSImage? { nil }
    init(_ uri: String) { self.uri = uri }
    func focus() { text.window?.makeFirstResponder(text) }
    func close() async -> Bool { true }
}

/// An editor area in a window (unseen, as every test's is), with its panes side by side as the user left them. Each of
/// `panes` is a row of tabs, the first one in front.
@MainActor private final class Desk {
    let app: AppModel, area: EditorArea, window: NSWindow
    init(_ panes: String...) async throws {
        _ = testHome
        let tabs = Builtin("test.typed", "Typed", "", icon: "doc") { _ in
            Contributions(tabs: [TabProvider(schemes: ["session", "page"]) { Typed($0) }])
        }
        app = AppModel(builtins: [tabs])
        app.extensions.reload()
        var layout = WorkspaceLayout()
        for pane in panes {
            let gid = layout.newGroup(beside: layout.root?.sessions.last, vertical: true)
            for uri in pane.split(separator: " ") { layout.add(String(uri), to: gid, select: false) }
        }
        layout.manual = true
        app.workbench.layouts["w"] = layout
        area = EditorArea(app: app, workspaceId: "w")
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = area.view
        window.orderFrontRegardless()
        area.render()
        #expect(try await waitFor { self.area.contents.count == panes.count })   // built one per run-loop turn
    }
    func done() { window.orderOut(nil) }
    func tab(_ uri: String) throws -> String { try #require(area.layout.tab(uri: uri)?.id) }
    func text(_ uri: String) throws -> NSTextView {
        try #require((area.contents[try tab(uri)] as? Typed)?.text)
    }
    /// The tab that has the keys.
    var keys: String? {
        area.contents.values.first { ($0 as? Typed)?.text === window.firstResponder }?.uri
    }
}

/// A page closed gives the keys back to the chat it was opened from, not to the first of all.
@MainActor @Test(arguments: ["session:a", "session:b", "session:c"])
func aClosedPageGivesTheKeysBackToTheChatItWasOpenedFrom(chat: String) async throws {
    let desk = try await Desk("session:a", "session:b", "session:c")
    defer { desk.done() }
    desk.window.makeFirstResponder(try desk.text(chat))   // as a click there does
    desk.area.open("page:x", split: .right)
    #expect(try await waitFor { desk.keys == "page:x" })
    desk.area.closeTab(try desk.tab("page:x"))
    #expect(try await waitFor { desk.keys == chat })
    #expect(desk.area.layout.focusedGroup?.selectedTab?.uri == chat)
}

/// While one pane fills the area, a tab closed in it leaves the keys there: where you were before is out of sight.
@MainActor @Test func aZoomedPaneKeepsTheKeys() async throws {
    let desk = try await Desk("session:a", "session:b page:x")
    defer { desk.done() }
    desk.window.makeFirstResponder(try desk.text("session:a"))
    desk.area.select(try desk.tab("page:x"))
    let pane = desk.area.layout.focused
    desk.area.zoomed = pane
    desk.area.redraw()
    desk.area.drop(try desk.tab("page:x"))
    #expect(desk.area.zoomed == pane && desk.area.layout.focused == pane)
    #expect(try await waitFor { desk.keys == "session:b" })
}
