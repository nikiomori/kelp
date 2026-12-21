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

    /// The commit that ends a merge has no Undo to keep, so its banner offers none.
    @Test func theCommitThatEndsAMergeOffersNoUndo() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.git("switch", "-qc", "side")
        try rig.git("commit", "-q", "--allow-empty", "-m", "side")
        try rig.git("switch", "-q", "main")
        let vc = try await undoPanel(rig)
        defer { vc.view.window?.orderOut(nil) }
        for merging in [true, false] {
            if merging { try rig.git("merge", "-q", "--no-commit", "--no-ff", "side") }
            try rig.write("kept.txt", "\(merging)\n")
            let message = "Merge is \(merging)"
            let result = await GitCommit.run(rig.app, rig.workspace.id, message: message, push: false, amend: false)
            #expect(result.committed && (undoButton(on: "Committed “\(message)”") == nil) == merging)
        }
    }

    /// What the user does to the plan while its first commit (a.txt) is being made.
    struct PlanEdit: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let edit: @MainActor @Sendable (SourceControlController) -> Void
        /// The commits made, oldest first, as "message: files".
        let made: [String]
        /// What waits in the plan after them.
        var left: [String] = []
        /// Whether the commits go out when they were asked to.
        var pushes = true
    }
    nonisolated static let planEdits = [
        PlanEdit(testDescription: "nothing", edit: { _ in }, made: ["a: a.txt", "b: b.txt", "c: c.txt"]),
        PlanEdit(testDescription: "Discard Plan", edit: { $0.discardPlan() }, made: ["a: a.txt"], pushes: false),
        PlanEdit(
            testDescription: "a later card removed", edit: { $0.editPlan { $0.commits.remove(at: 1) } },
            made: ["a: a.txt", "c: c.txt"]),
        PlanEdit(
            testDescription: "the card being made removed", edit: { $0.editPlan { $0.commits.remove(at: 0) } },
            made: ["a: a.txt", "b: b.txt", "c: c.txt"]),
        PlanEdit(
            testDescription: "a later message edited", edit: { $0.editPlan { $0.commits[2].message = "c2" } },
            made: ["a: a.txt", "b: b.txt", "c2: c.txt"]),
        PlanEdit(
            testDescription: "a file moved between later cards", edit: { $0.editPlan { $0.move("c.txt", to: 1) } },
            made: ["a: a.txt", "b: b.txt c.txt"]),
        PlanEdit(
            testDescription: "the file being committed moved", edit: { $0.editPlan { $0.move("a.txt", to: 1) } },
            made: ["a: a.txt", "b: b.txt", "c: c.txt"]),
        PlanEdit(
            testDescription: "a file moved into the card being made", edit: { $0.editPlan { $0.move("b.txt", to: 0) } },
            made: ["a: a.txt", "a: b.txt", "c: c.txt"]),
        PlanEdit(
            testDescription: "a new commit with no message yet", edit: { $0.editPlan { $0.move("c.txt", to: 3) } },
            made: ["a: a.txt", "b: b.txt"], left: [": c.txt"], pushes: false)
    ]

    /// The plan's commits follow the plan as it stands: what the user changes while one is being made counts for the
    /// rest. The commits really made are the ones the banner's Undo takes back into the plan. A discarded plan isn't
    /// pushed; the rest is.
    @Test(arguments: planEdits, [false, true])
    func aPlanEditedWhileItsCommitsAreMadeIsFollowed(_ row: PlanEdit, push: Bool) async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let origin = rig.root.appendingPathComponent("origin.git").path
        try rig.git("init", "-q", "--bare", origin)
        try rig.git("remote", "add", "origin", origin)
        try rig.git("push", "-qu", "origin", "main")
        let vc = try await undoPanel(rig), wid = rig.workspace.id, start = try gitLine(rig, "rev-parse", "HEAD")
        defer { vc.view.window?.orderOut(nil) }
        // The first commit waits in its hook until the edit is made.
        let hook = rig.repo + "/.git/hooks/pre-commit"
        try FileManager.default.createDirectory(
            atPath: (hook as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "#!/bin/sh\ntouch \"$0.at\"\nwhile [ ! -e \"$0.go\" ]; do sleep 0.02; done\n".write(
            toFile: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)
        let names = ["a", "b", "c"]
        for name in names { try rig.write(name + ".txt", name) }
        vc.plans[wid] = CommitPlan(
            agent: "Claude Code", proposed: names.map { PlannedCommit(files: [$0 + ".txt"], message: $0) },
            changed: names.map { $0 + ".txt" })
        vc.makeCommits(push: push)
        #expect(try await waitFor { FileManager.default.fileExists(atPath: hook + ".at") })
        row.edit(vc)
        try "".write(toFile: hook + ".go", atomically: true, encoding: .utf8)
        #expect(try await waitFor { !vc.busy })

        let log = try gitLine(rig, "log", "--reverse", "--format=|%s:", "--name-only", start + "..HEAD")
        let made = log.split(separator: "|").map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }
        #expect(made == row.made)
        func plan() -> [String] {
            (vc.plans[wid]?.commits ?? []).map { $0.message + ": " + $0.files.joined(separator: " ") }
        }
        #expect(plan() == row.left)
        let pushed = try gitLine(rig, "rev-parse", "origin/main") != start
        #expect(pushed == (push && row.pushes))
        guard !pushed else { return }
        let words = "\(made.count) commits made"
        #expect(try await waitFor { undoButton(on: words) != nil })
        click(try #require(undoButton(on: words)))
        #expect(try await waitFor { plan() == row.made + row.left })
        #expect(try gitLine(rig, "rev-parse", "HEAD") == start)
    }

    /// Commits planned in a folder of repositories say they were made and offer no Undo, which would only be refused.
    @Test func plannedCommitsInAFolderOfRepositoriesOfferNoUndo() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("several").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for name in ["one", "two"] {
            let repo = folder + "/" + name
            try rig.git("clone", "-q", rig.repo, repo)
            for setting in ["name", "email"] {
                _ = try Git.line(["config", "user." + setting, "t"], cwd: repo, remotes: .none)
            }
            try "new".write(toFile: repo + "/new.txt", atomically: true, encoding: .utf8)
        }
        let project = try await rig.client.call(RepoAdd(path: folder))
        let place = try #require(try await rig.client.call(WorktreeList(repoId: project.id)).first)
        rig.app.repos.append(project)
        rig.app.worktrees.append(place)
        rig.app.workbench.workspaceId = place.id
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.view.window?.orderFrontRegardless()   // a banner shows in a window on screen
        defer { vc.view.window?.orderOut(nil) }
        vc.followWatches()
        #expect(try await waitFor { vc.repos?.count == 2 })
        let files = ["one/new.txt", "two/new.txt"]
        vc.plans[place.id] = CommitPlan(
            agent: "Claude Code", proposed: files.map { PlannedCommit(files: [$0], message: $0) }, changed: files)
        vc.makeCommits(push: false)
        let words = "2 commits made"
        #expect(try await waitFor { bannerButtons(on: words) != nil })
        #expect(bannerButtons(on: words)?.contains("Undo") == false)
    }
}

/// The titles of the buttons on the banner that says `words`, or nil when there's none.
@MainActor private func bannerButtons(on words: String) -> [String]? {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    let views = NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(all)
    let cards = views.filter { String(describing: type(of: $0)) == "BannerCard" }.map(all)
    return cards.first { $0.contains { ($0 as? NSTextField)?.stringValue == words } }?
        .compactMap { ($0 as? NSButton)?.title }
}
