import AppKit
import Core
import DesignKit
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A screen's open files in the sidebar: one row that folds them after the screen's chats, and a row for each file with
// its unsaved dot and git letter, and ✕ under the pointer.
private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-files-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
private let chat = Session(
    id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Fix login")
private let files = ["Sources/App.swift", "README.md"].map { TabURI.file(atlas.path + "/" + $0) }

/// The sidebar with `files` open in tabs on the project's screen.
@MainActor private func withFiles(_ check: @MainActor (SidebarController, NSOutlineView) throws -> Void) throws {
    try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat]) { vc, o in
        vc.filesOpen = []
        for uri in files { vc.app.workbench.layouts["w1"].add(uri) }
        vc.refresh(moving: false)
        try check(vc, o)
    }
}

@MainActor private func names(_ o: NSOutlineView) -> [String] {
    (0..<o.numberOfRows).compactMap { (o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell)?.title }
        .map(\.stringValue)
}

@MainActor private func cell(_ o: NSOutlineView, _ row: Int) throws -> SidebarCell {
    try #require(o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
}

extension OneAtATime {
    /// The files start folded under "2 open files", after the chats; opening the row lists them, and stays open the
    /// next time the list is made.
    @Test func aScreensOpenFilesFoldUnderOneRowAfterItsChats() throws {
        try withFiles { vc, o in
            #expect(names(o) == ["Atlas", "Fix login", "2 open files"])
            let row = try cell(o, 2)
            #expect(row.nameInk == row.ink(.dim))
            let fold = try #require(vc.node("o:w1"))
            o.expandItem(fold)
            #expect(names(o) == ["Atlas", "Fix login", "2 open files", "App.swift", "README.md"])
            #expect(vc.filesOpen == ["o:w1"])
            vc.shape = []
            vc.refresh(moving: false)
            #expect(names(o).suffix(2) == ["App.swift", "README.md"])   // still open
            o.collapseItem(try #require(vc.node("o:w1")) as SidebarController.Node)
            #expect(vc.filesOpen.isEmpty)
        }
    }

    /// A file's row: its name in the ink, its git letter in grey (U for a file git doesn't track yet), and ✕ in the
    /// slot under the pointer. The row that folds them shows no ✕.
    @Test(arguments: [("M", "M", "M"), ("?", "?", "U"), (".", "M", "M"), ("A", ".", "A")])
    func aFilesRowSaysItsGitState(index: String, worktree: String, letter: String) throws {
        try withFiles { vc, o in
            vc.app.land(
                GitEvent(
                    worktree: vc.app.gitKey("w1"),
                    changes: [FileChange(path: "Sources/App.swift", index: index, worktree: worktree)]))
            o.expandItem(try #require(vc.node("o:w1")) as SidebarController.Node)
            let file = try cell(o, 3), other = try cell(o, 4), fold = try cell(o, 2)
            file.update()
            #expect(file.title.stringValue == "App.swift" && file.nameInk == file.ink(.full))
            #expect(file.trailing.stringValue == letter)
            #expect(file.toolTip == "Sources/App.swift")
            other.update()
            #expect(other.trailing.isHidden)   // README.md has no changes
            for row in [file, fold] {
                row.hovering = true
                row.showAction()
            }
            #expect(!file.action.isHidden && file.action.toolTip == String(localized: "Close File"))
            #expect(fold.action.isHidden)
        }
    }

    /// A group with no chats still says what else is open there ("2 terminals"), its files on their own row under it.
    @Test func aGroupWithFilesStillSaysWhatElseIsOpen() throws {
        let group = Worktree(
            id: "w2", repoId: "r1", branch: "main", path: atlas.path + "/g", createdAt: Date(timeIntervalSince1970: 1))
        try withSidebar(repos: [atlas], worktrees: [home, group], sessions: [chat]) { vc, o in
            for uri in [TabURI.session("t1"), TabURI.session("t2"), files[0]] {
                vc.app.workbench.layouts["w2"].add(uri)
            }
            vc.refresh(moving: false)
            let row = o.row(forItem: try #require(vc.node("w:w2")) as SidebarController.Node)
            let screen = try cell(o, row)
            screen.update()
            #expect(screen.detail.stringValue == "2 terminals")
            #expect(try cell(o, row + 1).node.key == "o:w2")
        }
    }
}
