import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The browser beside what only the chats bring: Agents Overview, and the keys that are a terminal's there.
extension OneAtATime {
    /// Agents Overview has no panels of a project, but beside a page they stay: its tabs are among them.
    @Test func thePanelsStayForOverviewBesideAPage() async throws {
        let rig = try HalvesRig(), panels = rig.main.right.item
        defer { rig.end() }
        rig.bench.show(page: TabURI.overview)
        #expect(try await waitFor { panels.isCollapsed && !rig.main.isSliding })
        rig.see(.both)
        #expect(try await waitFor { !panels.isCollapsed && !rig.main.isSliding })
        rig.see(.chats)
        #expect(try await waitFor { panels.isCollapsed && !rig.main.isSliding })
    }

    /// ⌘T is a tab where the page has the keys and a terminal where the chats do, and its menu item says which.
    @Test(arguments: [
        ("terminal.new", "New Tab", "New Terminal"), ("workspace.newGroup", "New Private Tab", "New Group")
    ]) func aKeyIsForTheHalfThatHasThem(command: String, there: String, here: String) throws {
        let rig = try HalvesRig()
        defer { rig.end() }
        let item = rig.delegate.item(try #require(rig.app.extensions.command(command)))
        func title() -> String {
            #expect(rig.delegate.validateMenuItem(item))
            return item.title
        }
        #expect(title() == here)
        rig.bench.showWeb()
        #expect(title() == there)
        let place = try #require(rig.bench.place as? BrowserPlace)
        place.restore()
        place.tabs.open("http://127.0.0.1:9/")
        rig.delegate.runCommand(item)
        #expect(command == "terminal.new" ? place.command != nil : place.all.isPrivate)
        place.closeCommand()
        rig.bench.showChats()
        #expect(title() == here)
    }

    /// The key that opened the line closes it, the other one only changes what comes first, and ⌘W closes no tab.
    @Test func theKeysWhileItIsOpen() async throws {
        let rig = try LineRig(), place = rig.place, front = try #require(place.tabs.front)
        defer { rig.end() }
        rig.halves.bench.showWeb()
        try rig.press("workspace.new")
        let line = try #require(place.command)
        #expect(line.isVisible && line.parent === rig.halves.window)
        try rig.press("terminal.new")
        #expect(place.command === line && line.list.first == .pages)
        try rig.press("editor.closeTab")
        await Task {}.value   // a tab closes a turn later
        #expect(place.command == nil && place.tabs[front] != nil)
        try rig.press("workspace.new")
        try rig.press("workspace.new")
        #expect(place.command == nil)
    }
}
