import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import KelpApp
@testable import KelpKit

/// Windows the sidebars sit in for a test: kept, as a view only holds its window weakly.
@MainActor private enum Held { static var windows: [NSWindow] = [] }

extension OneAtATime {
    /// A row measures what stands beside its marks by fitting size, which lays each view out in an engine of its own
    /// (most of a row's update), so it keeps each view's width until the view's intrinsic size changes. Every view of
    /// every kind of row still measures as its fitting size, after its text, state and the sidebar's width change.
    @Test func aRowsViewsAreMeasuredAsTheirFittingSize() async throws {
        _ = NSApplication.shared
        _ = testHome
        let app = AppModel(builtins: Builtins.all)
        let states: [AgentStatus] = [.working, .waiting, .error, .done]
        app.repos = (0..<3).map {
            Repo(id: "r\($0)", name: "Project with a long name \($0)", path: "/tmp/kelp-w/p\($0)")
        }
        app.worktrees = app.repos.flatMap { repo in
            (0..<2).map {
                Worktree(
                    id: "\(repo.id)-w\($0)", repoId: repo.id, branch: "feat/branch-\($0)", path: repo.path + "/w\($0)",
                    note: $0 == 1 ? "A note" : "")
            }
        }
        func sessions(_ round: Int) -> [Session] {
            app.worktrees.enumerated().flatMap { n, worktree in
                states.indices.map {
                    Session(
                        id: "\(worktree.id)-s\($0)", worktreeId: worktree.id, cwd: "/", command: "claude",
                        agent: "claude", status: states[($0 + n + round) % states.count],
                        title: String(repeating: "Task ", count: 1 + round * 2) + "\(n) \($0)",
                        summary: "May I run the tests?")
                }
            }
        }
        app.sessions = sessions(0)
        let sidebar = SidebarController(app: app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 1600), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentViewController = sidebar
        window.orderFront(nil)
        Held.windows.append(window)
        for round in 0..<2 {
            if round == 1 {
                app.sessions = sessions(1)
                window.setContentSize(NSSize(width: 240, height: 1600))
            }
            sidebar.view.layoutSubtreeIfNeeded()
            let outline = try #require(sidebar.outline)
            let cells = (0..<outline.numberOfRows).compactMap {
                outline.rowView(atRow: $0, makeIfNecessary: true)?.subviews.first as? SidebarCell
            }
            #expect(cells.count == outline.numberOfRows && cells.count > 30)
            for cell in cells {
                cell.update()
                let row = try #require(cell.changes.superview as? NSStackView)
                for view in row.views where !view.isHidden {
                    // The fitting size itself rounds to half a point either way from one call to the next.
                    #expect(abs(cell.width(of: view) - view.fittingSize.width) <= 0.5, "\(cell.node.kind): \(view)")
                }
            }
        }
    }
}
