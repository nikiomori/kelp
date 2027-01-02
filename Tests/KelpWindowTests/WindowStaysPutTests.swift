import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// What someone does in the main window, one after another in the same window. None of it changes the window's frame: a
/// layout that couldn't fit grew the window past the screen instead (44 pt down with the sidebar put away, a pane's
/// width to the right for each browser pane opened beside the others, the start page's column with the inspector opened
/// in a narrow window). The inspector's panels come last: the one they end on stays.
enum WindowMove: String, CaseIterable, Sendable {
    case sidebarAwayAndBack, sidebarAwayWithProjectsBar, inspectorAwayAndBack, focusModeAndPeeks
    case browserPanesBeside, browserPanesBelow, filePanesBeside, manyTabs, everyInspectorPanel

    @MainActor func run(_ main: MainWindowController, _ rig: AppRig, step: () async throws -> Void) async throws {
        let area = try #require(main.editors.current)
        switch self {
        case .sidebarAwayAndBack:
            main.toggleSidebarPanel()
            try await step()
            main.toggleSidebarPanel()
        case .sidebarAwayWithProjectsBar:
            rig.app.settings.set(SettingKeys.projectsBar, true)
            main.toggleSidebarPanel()
            try await step()
            main.toggleSidebarPanel()
        case .inspectorAwayAndBack:
            main.toggleInspectorPanel()
            try await step()
            main.toggleInspectorPanel()
        case .focusModeAndPeeks:
            main.toggleFocusMode()
            for side in main.sides {
                main.peek(side)
                try await step()
                main.endPeek(animated: false)
            }
            main.toggleFocusMode()
        case .browserPanesBeside, .browserPanesBelow:
            // Each makes a web view: as many as are too wide, or too tall, for the pane they share.
            area.arrangedByHand()
            let beside = self == .browserPanesBeside
            for page in 0..<(beside ? 4 : 8) {
                area.open(TabURI.agentPage("about:blank#\(page)"), split: beside ? .right : .down)
            }
        case .filePanesBeside:
            area.arrangedByHand()
            for name in ["a.txt", "b.md", "a.txt", "b.md"] {
                area.open(TabURI.file(rig.repo + "/" + name), split: .right, reuse: false)
            }
        case .manyTabs:   // only the one in front is built
            for page in 0..<30 { area.layout.add(TabURI.agentPage("about:blank#\(page)")) }
            area.open(TabURI.file(rig.repo + "/a.txt"))
        case .everyInspectorPanel:
            for panel in main.inspector.panels.map(\.id) {
                main.showInspector(panel: panel)
                try await step()
            }
        }
    }
}

/// Runs what was set off for the next turns, then lays the window out.
@MainActor private func settle(_ window: NSWindow) async {
    for _ in 0..<20 { await Task.yield() }
    window.layoutIfNeeded()
}

extension OneAtATime {
    @Test(arguments: [NSSize(width: 1100, height: 560), NSSize(width: 960, height: 400)])
    func theMainWindowKeepsItsFrame(size: NSSize) async throws {
        Motion.pinned = true
        defer { Motion.pinned = nil }
        // The window saves its frame, the split its columns and the inspector its state: each test starts from none,
        // and leaves the next one what it found (kept at 960 pt, the next test's window is narrow).
        let kept = ["NSWindow Frame main", "inspector.collapsed", "NSSplitView Subview Frames main.split"]
            .map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) } }
        for (key, _) in kept { UserDefaults.standard.removeObject(forKey: key) }
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.md": "# b\n"])
        defer { rig.done() }
        rig.app.extensions.reload()   // the browser's and the files' tabs
        let main = MainWindowController(app: rig.app)
        let window = try #require(main.window)
        let frame = NSRect(origin: NSPoint(x: 100, y: 100), size: size)
        window.setFrame(frame, display: false)
        main.showWorkspace(rig.workspace.id)
        await settle(window)
        let area = try #require(main.editors.current), closed = main.sides.map(\.item.isCollapsed)
        for move in WindowMove.allCases {
            let step: () async throws -> Void = {
                await settle(window)
                #expect(window.frame == frame, "\(move) \(window.frame)")
            }
            try await step()
            try await move.run(main, rig, step: step)
            try await step()
            // The next move starts as the first did: no tabs, both panels docked, the columns open or closed as then.
            area.contents = [:]
            area.layout = WorkspaceLayout()
            area.render()
            for key in [SettingKeys.projectsBar, SettingKeys.sidebarAutoHide, SettingKeys.inspectorAutoHide] {
                rig.app.settings.set(key, false)
            }
            await settle(window)
            window.setFrame(frame, display: false)
            for (side, was) in zip(main.sides, closed) { side.item.isCollapsed = was }
        }
    }

    /// A window is fitted into its display's visible part: shrunk to it, its top kept, moved in from the edges.
    @Test(arguments: [
        (NSRect(x: 100, y: 100, width: 800, height: 600), NSRect(x: 100, y: 100, width: 800, height: 600)),   // fits
        (NSRect(x: 0, y: -200, width: 1600, height: 1200), NSRect(x: 0, y: 0, width: 1440, height: 875)),   // larger
        (NSRect(x: 1000, y: 300, width: 800, height: 600), NSRect(x: 640, y: 275, width: 800, height: 600)),   // right
        (NSRect(x: -300, y: -100, width: 800, height: 600), NSRect(x: 0, y: 0, width: 800, height: 600)),   // left, low
        (NSRect(x: 200, y: 100, width: 800, height: 1000), NSRect(x: 200, y: 0, width: 800, height: 875))   // too tall
    ])
    func aWindowIsFittedOntoItsDisplay(_ frame: NSRect, _ fitted: NSRect) {
        #expect(NSWindow.fitted(frame, in: NSRect(x: 0, y: 0, width: 1440, height: 875)) == fitted)
    }
}
