import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

extension OneAtATime {
    /// Once the panes are yours, a file ⌘-clicked in a terminal opens as a tab in the pane on the terminal's right: the
    /// first makes that pane, the next (a path or a file:// link) joins it, and the file takes the focus. One already
    /// open is shown where it is. Before any split by hand, Kelp's own layout places it as before: in one pane.
    @Test func aFileClickedInATerminalOpensInThePaneOnItsRight() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n", "c.txt": "c\n"])
        let app = rig.app, main = MainWindowController(app: rig.app)
        defer {
            withExtendedLifetime(main) {}
            rig.done()
        }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        let s = try #require(await app.call(SessionCreate(worktreeId: rig.workspace.id, agent: "shell")))
        app.upsert(s)
        area.open(TabURI.session(s.id))
        let terminal = try #require(area.layout.tab(uri: TabURI.session(s.id)))
        func pane(of name: String) -> String? {
            area.layout.allTabs.first { TabURI.filePath($0.uri).path.hasSuffix("/" + name) }.flatMap {
                area.layout.group(of: $0.id)
            }
        }
        #expect(TerminalPaths.open("c.txt", cwd: rig.repo, session: s.id, flags: [], in: app))
        #expect(area.layout.root?.sessions.count == 1)
        area.arrangedByHand()
        area.select(terminal.id)
        let left = try #require(area.layout.focused)
        #expect(TerminalPaths.open("a.txt", cwd: rig.repo, session: s.id, flags: [], in: app))
        let right = try #require(pane(of: "a.txt"))
        #expect(area.layout.root == .split(vertical: true, children: [.pane(left), .pane(right)]))
        #expect(area.layout.focused == right)
        area.select(terminal.id)
        PaneView.openLink(
            URL(fileURLWithPath: rig.repo + "/b.txt"), cwd: rig.repo, elsewhere: [], session: s.id, in: app)
        #expect(pane(of: "b.txt") == right && area.layout.root?.sessions.count == 2)
        area.select(terminal.id)
        PaneView.openLink(
            URL(fileURLWithPath: rig.repo + "/c.txt"), cwd: rig.repo, elsewhere: [], session: s.id, in: app)
        let shown = try #require(area.layout.focusedGroup?.selectedTab?.uri)
        #expect(pane(of: "c.txt") == left && TabURI.filePath(shown).path.hasSuffix("/c.txt"))
        #expect(area.layout.allTabs.count == 4)
    }
}
