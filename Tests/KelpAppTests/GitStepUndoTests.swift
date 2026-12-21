import AppKit
import Core
import GitKit
import TestSupport
import Testing

@testable import BuiltinGit
@testable import KelpApp
@testable import KelpKit

/// A git step taken with Kelp's buttons says so in a banner whose Undo takes it back, as Source Control shows it: the
/// real controller, a real daemon and a real git repository, in a window that's never shown.
/// Banners are the process's one stack: these run one at a time.
extension OneAtATime {
    /// Source Control on the rig's workspace, with its status and graph read.
    private func undoPanel(_ rig: AppRig) async throws -> SourceControlController {
        let vc = SourceControlController(app: rig.app)
        rig.app.part { LivePanel() }.controller = vc   // as the built-in does when it makes the panel
        rig.show(vc, 320, 700)
        vc.view.window?.orderFrontRegardless()   // a banner shows in a window on screen
        vc.followWatches()
        #expect(try await waitFor { !vc.commits.isEmpty })
        return vc
    }

    private func gitLine(_ rig: AppRig, _ args: String...) throws -> String {
        try Git.line(args, cwd: rig.repo, remotes: .none)
    }

    /// A commit's Undo: the commit goes, its changes are staged again, and its message is back in the box.
    @Test func aCommitsUndoBringsBackItsChangesAndItsMessage() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = try await undoPanel(rig), before = try gitLine(rig, "rev-parse", "HEAD")
        defer { vc.view.window?.orderOut(nil) }
        try rig.write("kept.txt", "b\n")
        #expect(try await waitFor { !vc.changes.isEmpty })
        vc.message.string = "Fix login\n\nWhy it broke"
        vc.commit(push: false, amend: false)
        let words = "Committed “Fix login”"
        #expect(try await waitFor { undoButton(on: words) != nil })
        #expect(try gitLine(rig, "rev-parse", "HEAD") != before && vc.message.string.isEmpty)
        click(try #require(undoButton(on: words)))
        #expect(try await waitFor { (try? gitLine(rig, "rev-parse", "HEAD")) == before })
        #expect(try await waitFor { vc.message.string == "Fix login\n\nWhy it broke" })
        #expect(try gitLine(rig, "diff", "--cached", "--name-only") == "kept.txt")
    }

    /// Cherry-Pick in the graph's menu goes in at once, with no question first: its banner's Undo takes it back.
    @Test func aCherryPickNeedsNoSheetAndIsUndone() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.git("switch", "-qc", "other")
        try rig.write("c.txt", "c\n")
        try rig.git("add", "c.txt")
        try rig.git("commit", "-qm", "c")
        try rig.git("switch", "-q", "main")
        let vc = try await undoPanel(rig), before = try gitLine(rig, "rev-parse", "HEAD")
        defer { vc.view.window?.orderOut(nil) }
        let picked = try gitLine(rig, "rev-parse", "other")
        // The banner names the branch: the graph and the branch's info come in apart.
        #expect(try await waitFor { vc.commits.contains { $0.hash == picked } && vc.info?.current == "main" })
        let commit = try #require(vc.commits.first { $0.hash == picked })
        vc.act(.cherryPick, on: commit)
        let words = "Cherry-picked \(picked.prefix(7)) onto main"
        #expect(try await waitFor { undoButton(on: words) != nil })
        #expect(NSApp.windows.allSatisfy { $0.attachedSheet == nil })
        #expect(try gitLine(rig, "log", "-1", "--format=%s") == "c")
        click(try #require(undoButton(on: words)))
        #expect(try await waitFor { (try? gitLine(rig, "rev-parse", "HEAD")) == before })
    }

    /// Undo puts a message back only where nothing new was written since, and keeps it for a workspace not on screen.
    @Test(arguments: [("", "Fix login"), ("Newer words", "Newer words")])
    func aMessageComesBackOnlyToAnEmptyBox(box: String, shown: String) async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = try await undoPanel(rig)
        defer { vc.view.window?.orderOut(nil) }
        vc.message.string = box
        vc.putBack("Fix login", in: rig.workspace.id)
        #expect(vc.message.string == shown)
        vc.putBack("Elsewhere", in: "another")
        #expect(vc.drafts["another"] == "Elsewhere")
    }
}
