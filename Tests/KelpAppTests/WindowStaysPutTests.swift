import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import KelpApp
@testable import KelpKit

/// What someone does in the main window, each a row. None of it changes the window's frame: a layout that couldn't fit
/// grew the window past the screen instead (44 pt down with the sidebar put away, a pane's width to the right for each
/// browser pane opened beside the others, the start page's column with the inspector opened in a narrow window).
enum WindowMove: String, CaseIterable, Sendable {
    case sidebarAwayAndBack, sidebarAwayWithProjectsBar, inspectorAwayAndBack, focusModeAndPeeks, everyInspectorPanel
    case browserPanesBeside, browserPanesBelow, filePanesBeside, manyTabs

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
        case .everyInspectorPanel:
            for panel in main.inspector.panels.map(\.id) {
                main.showInspector(panel: panel)
                try await step()
            }
        case .browserPanesBeside, .browserPanesBelow:
            area.arrangedByHand()
            for page in 0..<8 {
                area.open(TabURI.agentPage("about:blank#\(page)"), split: self == .browserPanesBeside ? .right : .down)
            }
        case .filePanesBeside:
            area.arrangedByHand()
            for name in ["a.txt", "b.md", "a.txt", "b.md"] {
                area.open(TabURI.file(rig.repo + "/" + name), split: .right, reuse: false)
            }
        case .manyTabs:
            for page in 0..<30 { area.open(TabURI.agentPage("about:blank#\(page)")) }
        }
    }
}

extension OneAtATime {
    @Test(arguments: WindowMove.allCases, [NSSize(width: 1100, height: 560), NSSize(width: 960, height: 400)])
    func theMainWindowKeepsItsFrame(_ move: WindowMove, size: NSSize) async throws {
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
        let bar = rig.app.settings[SettingKeys.projectsBar], sidebar = rig.app.settings[SettingKeys.sidebarAutoHide]
        let inspector = rig.app.settings[SettingKeys.inspectorAutoHide]
        defer {
            rig.app.settings.set(SettingKeys.projectsBar, bar)
            rig.app.settings.set(SettingKeys.sidebarAutoHide, sidebar)
            rig.app.settings.set(SettingKeys.inspectorAutoHide, inspector)
        }
        let main = MainWindowController(app: rig.app)
        let window = try #require(main.window)
        let frame = NSRect(origin: NSPoint(x: 100, y: 100), size: size)
        window.setFrame(frame, display: false)
        main.showWorkspace(rig.workspace.id)
        let step = {
            for _ in 0..<20 { await Task.yield() }   // what each step sets off on the next turns
            window.layoutIfNeeded()
            #expect(window.frame == frame, "\(move) \(window.frame)")
        }
        try await step()
        try await move.run(main, rig, step: step)
        try await step()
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
