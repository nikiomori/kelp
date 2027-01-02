import AppKit
import Core
import Daemon
import DesignKit
import Foundation
import GitKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinActivity
@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@_spi(Window) @testable import KelpKit

/// Source Control as the user sees it: the real controller, a real daemon and a real git repository, in a window that's
/// never shown. Rows are read back out of its outline.
@MainActor private func texts(_ v: NSView) -> [String] {
    var out: [String] = []
    if let t = v as? NSTextField, !t.stringValue.isEmpty, !t.isHidden { out.append(t.stringValue) }
    for s in v.subviews where !s.isHidden { out += texts(s) }
    return out
}
@MainActor private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
@MainActor private func outlines(in v: NSView) -> [NSOutlineView] {
    (v as? NSOutlineView).map { [$0] } ?? v.subviews.flatMap(outlines)
}

extension AppOfItsOwn {
    @Test func sourceControlListsStagedAndChangedFilesFromTheDaemon() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n", "gone.txt": "x\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")   // changed, not staged
        try rig.git("rm", "-q", "gone.txt")
        try rig.write("staged.txt", "new\n")
        try rig.git("add", "staged.txt")
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.view.layoutSubtreeIfNeeded()
        #expect(vc.worktreeId == rig.workspace.id)   // it follows the workspace on screen by itself
        vc.followWatches()   // now that it is in a window: watches the workspace, the daemon pushes its git
        let outline = try #require(outlines(in: vc.view).first)
        func rows() -> [String] {
            (0..<outline.numberOfRows).flatMap {
                (outline.view(atColumn: 0, row: $0, makeIfNecessary: true)).map(texts) ?? []
            }
        }
        #expect(try await waitFor { rows().contains("staged.txt") })
        let shown = rows()
        #expect(shown.contains("staged.txt") && shown.contains("kept.txt") && shown.contains("gone.txt"), "\(shown)")
        #expect(shown.contains { $0.localizedCaseInsensitiveContains("Staged") })   // its section header
        let staged = try #require(shown.firstIndex(of: "staged.txt")),
            changed = try #require(shown.firstIndex(of: "kept.txt"))
        #expect(staged < changed)   // staged first, then the rest, as VS Code lists them
        // A changed file's row drags out as the file itself (into an agent's terminal, Finder); a section or a deleted
        // file doesn't.
        let urls = (0..<outline.numberOfRows).compactMap {
            vc.outlineView(outline, pasteboardWriterForItem: outline.item(atRow: $0) as Any) as? URL
        }
        #expect(urls.map(\.lastPathComponent).sorted() == ["kept.txt", "staged.txt"], "\(urls)")
        #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        // A file under a commit in the graph drags out too, unless that commit or a change not committed yet deleted
        // it (gone.txt is removed and staged).
        func dragged(_ path: String, _ status: String = "M") -> URL? {
            let change = FileChange(path: path, index: status, worktree: ".")
            let node = SourceControlController.Node(.commitFile("c0ffee", change))
            return vc.outlineView(vc.graphOutline, pasteboardWriterForItem: node) as? URL
        }
        #expect(dragged("kept.txt")?.lastPathComponent == "kept.txt")
        #expect(dragged("kept.txt", "D") == nil && dragged("gone.txt") == nil)
        // Outside Kelp (Finder, another app), both lists offer a copy: Source Control never moves a file.
        let outside = [outline, vc.graphOutline].map {
            $0.draggingSession(NSDraggingSession(), sourceOperationMaskFor: .outsideApplication)
        }
        #expect(outside == [.copy, .copy])
    }

    /// Staged Changes and Changes each say their own lines; alone, a section says everything not committed yet. With
    /// both and no counts of each (an older daemon), neither says a sum that isn't its own.
    @Test func eachSectionSaysItsOwnLines() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        let outline = try #require(outlines(in: vc.view).first)
        vc.followWatches()
        #expect(try await waitFor { !vc.commits.isEmpty })   // the daemon's read is in, and the graph with it
        let read = try #require(rig.app.latest(GitEvent.self, vc.gitKey ?? ""))
        let staged = FileChange(path: "s.txt", index: "M", worktree: "."),
            edited = FileChange(path: "kept.txt", index: ".", worktree: "M")
        @MainActor func said(_ changes: [FileChange], _ parts: (LineStats, LineStats)?) -> [String] {
            var event = read
            (event.changes, event.stats) = (changes, LineStats(added: [.code: 8], removed: [.code: 2]))
            (event.staged, event.unstaged) = (parts?.0, parts?.1)
            vc.apply(event)
            vc.view.layoutSubtreeIfNeeded()
            return (0..<outline.numberOfRows).compactMap {
                outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SectionCell
            }.map { texts($0).filter { $0.contains("+") }.joined() }
        }
        let parts = (LineStats(added: [.code: 1]), LineStats(added: [.code: 7], removed: [.code: 2]))
        #expect(said([staged, edited], parts) == ["+1", "+7 −2"])
        #expect(said([staged, edited], nil) == ["", ""])
        #expect(said([edited], nil) == ["+8 −2"])
    }

    /// Each workspace has its own commit message and its own running action: a switch leaves them where they were, and what
    /// ends in another workspace doesn't land on the one on screen.
    @Test func sourceControlKeepsEachWorkspacesWork() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app), here = rig.workspace.id
        rig.show(vc, 320, 700)
        vc.message.string = "half a message"
        GitSync.state(rig.app).running[here] = .init(title: "Pushing…", op: .push)
        vc.begin(here)
        vc.bind("another")
        #expect(vc.message.string.isEmpty && !vc.busy && vc.syncing == nil)
        vc.end(here)
        GitSync.state(rig.app).running[here] = nil
        vc.bind(here)
        #expect(vc.message.string == "half a message" && !vc.busy)
    }

    /// A status or graph read again keeps its rows: a file still changed keeps its node and its cell (one new cell per
    /// row on every change of the list was what the profile showed), and the graph's cells come back after a reload.
    @Test func sourceControlRowsAndCellsOutliveARebuild() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.followWatches()
        let outline = try #require(outlines(in: vc.view).first), graph = try #require(outlines(in: vc.view).last)
        @MainActor func row(_ path: String) -> Int? {
            (0..<outline.numberOfRows).first {
                (outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? FileCell)?.path == path
            }
        }
        #expect(try await waitFor { !(row("kept.txt") == nil || graph.numberOfRows < 1) })
        let kept = try #require(row("kept.txt"))
        let node = outline.item(atRow: kept) as AnyObject?,
            cell = outline.view(atColumn: 0, row: kept, makeIfNecessary: false)
        let commit = graph.view(atColumn: 0, row: 0, makeIfNecessary: true)
        vc.rebuild()
        #expect(outline.view(atColumn: 0, row: kept, makeIfNecessary: false) === cell)
        #expect(graph.view(atColumn: 0, row: 0, makeIfNecessary: false) === commit)
        try rig.write("new.txt", "n\n")
        vc.reloadAll()
        #expect(try await waitFor { !(row("new.txt") == nil) })
        #expect(outline.item(atRow: try #require(row("kept.txt"))) as AnyObject? === node)
    }

    /// Scrolling the graph shows each commit in a cell set aside by one that scrolled away, not in a new one.
    @Test func theGraphsCellsAreUsedAgainAsItScrolls() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        vc.collapsed = []   // open, whatever another test left in the defaults
        rig.show(vc, 320, 500)
        vc.followWatches()
        let graph = try #require(outlines(in: vc.view).last)
        #expect(try await waitFor { !(graph.numberOfRows < 1) })   // the project's one commit: the graph is up
        let hashes = (0...60).map { String(format: "%040x", $0) }   // 61 commits in a line, newest first
        vc.commits = hashes.indices.map { i in
            GraphCommit(
                hash: hashes[i], parents: i < 60 ? [hashes[i + 1]] : [], author: "", date: 0, subject: "c\(i)",
                refs: [], lane: 0, top: [], bottom: [])
        }
        vc.rebuildGraph()
        #expect(graph.numberOfRows >= 61)
        vc.graphHeight?.constant = 200   // a height of its own: one dragged in another test is a default too
        vc.graphHeight?.isActive = true
        vc.view.layoutSubtreeIfNeeded()
        var cells = Set<ObjectIdentifier>()
        for row in stride(from: 0, to: graph.numberOfRows, by: 4) {
            graph.scrollRowToVisible(row)
            graph.layoutSubtreeIfNeeded()
            graph.enumerateAvailableRowViews { rowView, _ in
                if let cell = rowView.view(atColumn: 0) as? CommitCell { cells.insert(ObjectIdentifier(cell)) }
            }
        }
        let shown = graph.rows(in: graph.visibleRect).length
        #expect(
            shown > 0 && shown < 40 && cells.count < shown + 20,
            "\(cells.count) cells for \(shown) rows on show; graph \(graph.visibleRect)")
    }

    /// With nothing to commit, the button says what is left to move: its words, then how many commits to pull and how
    /// many to push, in that order, and a side with nothing is left out. VoiceOver hears the counts in words.
    @Test func theCommitButtonCountsWhatToPullThenWhatToPush() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.followWatches()
        #expect(try await waitFor { !vc.commits.isEmpty })
        let button = try #require(vc.commitButton)
        let cases: [(ahead: Int, behind: Int, signs: [String], counts: [Int], heard: String?)] = [
            (4, 3, ["arrow.down", "arrow.up"], [3, 4], "Sync Changes, 3 to pull, 4 to push"),
            (4, 0, ["arrow.up"], [4], "Sync Changes, 4 to push"), (0, 0, [], [], nil)
        ]
        for row in cases {
            let branch = BranchInfo(
                current: "main", head: "abc1234", local: ["main"], remote: [], upstream: "origin/main",
                ahead: row.ahead, behind: row.behind, merging: false)
            vc.apply(GitEvent(worktree: vc.gitKey ?? "", changes: [], branches: branch, stats: LineStats()))
            #expect(button.counts.map(\.symbol) == row.signs && button.counts.map(\.count) == row.counts, "\(row)")
            #expect(row.heard == nil || button.accessibilityLabel() == row.heard, "\(row)")
            #expect(!button.title.contains("↑") && !button.title.contains("↓"), "\(button.title)")
            // The header's Pull and Push write the same counts, and keep their arrow alone with nothing to move.
            let header = [vc.bar.pull, vc.bar.push].map { $0.title.filter(\.isNumber) }
            #expect(header == [row.behind, row.ahead].map { $0 > 0 ? "\($0)" : "" }, "\(row)")
            #expect(vc.bar.pull.attributedTitle.length > 0 && vc.bar.push.attributedTitle.length > 0)
        }
    }

    /// A repository with no remote, nothing to commit: the button offers Publish to GitHub, lit as Commit is, the
    /// header's push arrow publishes too (with no count), and every commit in the graph is marked not pushed yet.
    @Test func aRepositoryWithNoRemoteOffersPublishToGitHub() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.followWatches()
        #expect(try await waitFor { !vc.commits.isEmpty && vc.info?.unpublished == 1 })
        let button = try #require(vc.commitButton)
        #expect(button.title == "Publish to GitHub" && button.primary && button.counts.isEmpty)
        #expect(vc.bar.push.isEnabled && vc.bar.push.toolTip?.hasPrefix("Publish to GitHub") == true)
        #expect(vc.bar.push.title.filter(\.isNumber).isEmpty)
        let graph = vc.graphOutline
        let cell = try #require(
            (0..<graph.numberOfRows).lazy.compactMap { graph.view(atColumn: 0, row: $0, makeIfNecessary: true) }
                .compactMap { $0 as? CommitCell }.first)
        #expect(cell.accessibilityHelp()?.contains("Not pushed yet") == true)
    }

    /// Back on a workspace seen before, its changes and graph show at once, before git is read again: switching used
    /// to read the whole graph each time.
    @Test func aWorkspaceShownAgainShowsItsGraphAtOnce() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app), here = rig.workspace.id
        rig.show(vc, 320, 700)
        vc.followWatches()
        #expect(try await waitFor { !vc.commits.isEmpty })
        vc.bind("another")
        #expect(vc.commits.isEmpty)
        vc.bind(here)
        #expect(vc.commits.count == 1 && vc.info?.current == "main")
        let graph = try #require(outlines(in: vc.view).last)
        #expect(graph.numberOfRows == 1)
    }

    /// A push started anywhere (the window bar's popover, a command) is the panel's too: it shows, and no second one
    /// starts beside it, from the panel or from anywhere else. Staging meanwhile doesn't end it.
    @Test func oneSyncRunsPerBranchWhoeverStartedIt() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app), here = rig.workspace.id
        rig.show(vc, 320, 700)
        let sync = GitSync.state(rig.app)
        sync.running[here] = .init(title: "Pushing…", op: .push)   // as the popover's push leaves it while it runs
        #expect(vc.busy && vc.syncing?.title == "Pushing…" && vc.syncing?.push == true)
        vc.begin(here)
        vc.end(here)
        #expect(vc.busy && vc.syncing?.title == "Pushing…")
        vc.pushPressed()   // refused here: nothing else runs
        #expect(vc.work[here] == nil && sync.running[here]?.op == .push)
        #expect(await GitSync.run(rig.app, here, [.pull]) != nil)   // and through GitSync itself
        #expect(sync.running[here]?.op == .push)
        sync.running[here] = nil
        #expect(!vc.busy && vc.syncing == nil)
    }

    /// Push in the ⋯ menu is the header's: it publishes a branch the remote doesn't have yet.
    @Test func theMoreMenusPushPublishesABranch() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let origin = rig.root.appendingPathComponent("origin.git").path
        try rig.git("init", "-q", "--bare", origin)
        try rig.git("remote", "add", "origin", origin)
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.followWatches()
        #expect(try await waitFor { vc.info != nil })
        let menu = vc.repositoryMenu(rig.workspace.id)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Push"))
        #expect(try await waitFor { vc.confirmed != nil })
        #expect(vc.confirmed == "Published main")
    }

    /// In a folder of repositories Push sends each one's commits and pulls nothing: a repository behind stays there.
    @Test func pushInAFolderOfRepositoriesDoesntPull() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("several").path
        func git(_ name: String, _ args: String...) throws -> String {
            try Git.line(args, cwd: folder + "/" + name, remotes: .none)
        }
        for name in ["ahead", "behind"] {
            let repo = folder + "/" + name, origin = rig.root.appendingPathComponent(name + ".git").path
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try rig.git("clone", "-q", "--bare", rig.repo, origin)
            try rig.git("clone", "-q", origin, repo)
            for setting in ["name", "email"] { _ = try git(name, "config", "user." + setting, "t") }
            _ = try git(name, "commit", "-q", "--allow-empty", "-m", "new")
        }
        _ = try git("behind", "push", "-q")
        _ = try git("behind", "reset", "-q", "--hard", "HEAD~1")
        let project = try await rig.client.call(RepoAdd(path: folder))
        let place = try #require(try await rig.client.call(WorktreeList(repoId: project.id)).first)
        rig.app.repos.append(project)
        rig.app.worktrees.append(place)
        rig.app.workbench.workspaceId = place.id
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.followWatches()
        #expect(try await waitFor { vc.repos?.count == 2 })
        vc.pushPressed()
        #expect(try await waitFor { vc.confirmed != nil })
        #expect(vc.confirmed == "Pushed")
        #expect(try git("ahead", "rev-parse", "origin/main") == git("ahead", "rev-parse", "HEAD"))
        #expect(try git("behind", "rev-parse", "origin/main~1") == git("behind", "rev-parse", "HEAD"))
    }

    /// The button's glow follows its capsule wherever the button sits: it used to be moved off by the button's own place.
    @Test func theCommitButtonsGlowStaysOnIt() throws {
        let b = SplitPushButton(title: "Commit", arrowTip: ""),
            host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        host.addSubview(b)
        b.frame = NSRect(x: 60, y: 40, width: 120, height: 28)
        b.layout()
        let glow = try #require(b.subviews.first { $0 is EdgeGlow })
        #expect(abs(glow.frame.midX - b.bounds.midX) < 4 && abs(glow.frame.midY - b.bounds.midY) < 4, "\(glow.frame)")
    }

    /// Words too long for the button (another language, a larger text size) end in "…" inside it: they ran over its left
    /// edge and under the arrow.
    @Test(arguments: [[], [(symbol: "arrow.down", count: 3), (symbol: "arrow.up", count: 37)]])
    func theCommitButtonsWordsStayInside(counts: [(symbol: String, count: Int)]) throws {
        let b = SplitPushButton(title: "Hacer commit de 128 archivos en la rama", arrowTip: "")
        b.counts = counts
        b.frame = NSRect(x: 0, y: 0, width: 180, height: 28)
        let cell = try #require(b.cell as? NSButtonCell)
        let pixels = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 28, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
        let size = b.attributedTitle.size()
        _ = cell.drawTitle(
            b.attributedTitle,
            withFrame: NSRect(x: 90 - size.width / 2, y: 6, width: size.width, height: size.height), in: b)
        let inked = (0..<240).filter { x in (0..<28).contains { pixels.colorAt(x: x, y: $0)?.alphaComponent ?? 0 > 0.1 }
        }
        #expect(
            try #require(inked.first) >= 5 && #require(inked.last) <= 180 - 32, "\(inked.first ?? 0)…\(inked.last ?? 0)"
        )
    }

    /// With nothing staged a commit takes everything, but not on the word of a status list cut at its limit.
    @Test func aCommitDoesntTakeEverythingFromACutList() {
        let one = FileChange(path: "a", index: ".", worktree: "M")
        #expect(GitCommit.takesEverything([one]))
        #expect(!GitCommit.takesEverything(Array(repeating: one, count: FileChange.limit)))
        #expect(!GitCommit.takesEverything([one, FileChange(path: "b", index: "M", worktree: ".")]))
    }

    /// A commit that went in with a push that didn't: not a push that worked, and no Undo.
    @Test func aFailedPushIsntReportedAsPushed() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        rig.show(SourceControlController(app: rig.app), 320, 700)   // the failure's banner needs a window
        try rig.git("remote", "add", "origin", rig.root.appendingPathComponent("gone").path)   // nowhere to push to
        try rig.write("kept.txt", "b\n")
        let r = await GitCommit.run(rig.app, rig.workspace.id, message: "m", push: true, amend: false)
        #expect(r.committed && !r.pushed)
        #expect(undoButton(on: "Committed “m”") == nil)   // a commit meant to be pushed has no Undo
    }

    /// A narrow inspector truncates what doesn't fit (the commit message's hint with the branch in it) instead of clipping
    /// the panel's right edge: the commit button's menu, the counts, the graph's labels.
    @Test func sourceControlFitsANarrowInspector() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 260, 700)
        vc.followWatches()
        #expect(try await waitFor { texts(vc.view).contains(where: { $0.hasPrefix("Message") }) })
        vc.view.layoutSubtreeIfNeeded()
        #expect(vc.view.fittingSize.width <= 260, "\(vc.view.fittingSize.width)")
    }
}

extension OneAtATime {
    /// Less room for the lists (a shorter window, or a CI strip coming in above them) never grows the window: the
    /// graph's dragged height gives way first. It was held over the window's own size, so a panel in its floater set
    /// the window's content past the window's top, and the bar and the panels' tops went with it.
    @Test func lessRoomShrinksTheGraphNotTheWindow() async throws {
        let kept = ["scm.graphHeight", "scm.collapsed"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) } }
        for (key, _) in kept { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(400, forKey: "scm.graphHeight")
        let names = (0..<12).map { "f\($0).txt" }
        let rig = try await AppRig(files: Dictionary(uniqueKeysWithValues: names.map { ($0, "a\n") }))
        defer { rig.done() }
        for name in names { try rig.write(name, "b\n") }
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 800)
        vc.followWatches()
        let outline = try #require(outlines(in: vc.view).first), graph = try #require(outlines(in: vc.view).last)
        #expect(try await waitFor(5) { !(outline.numberOfRows < 13 || graph.numberOfRows < 1) })
        let window = try #require(vc.view.window)
        window.setContentSize(NSSize(width: 320, height: 800))
        vc.view.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: 320, height: 600))
        vc.view.layoutSubtreeIfNeeded()
        #expect(vc.view.bounds.height == 600, "the window stayed \(vc.view.bounds.height) tall")
    }

    /// A few changes take their rows' height and the graph follows right under them, not half the panel down. Once the
    /// graph was dragged to a height of its own (200), it keeps that height, and the changes have the rest, as in VS
    /// Code: held to their rows, they put the divider back under them.
    @Test func theGraphFollowsAShortListOfChanges() async throws {
        let kept = ["scm.graphHeight", "scm.collapsed"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) } }   // the process's: put back
        for (key, _) in kept { UserDefaults.standard.removeObject(forKey: key) }
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")
        for dragged in [nil, 200] as [CGFloat?] {
            if let dragged { UserDefaults.standard.set(dragged, forKey: "scm.graphHeight") }
            let vc = SourceControlController(app: rig.app)
            rig.show(vc, 320, 800)
            vc.followWatches()
            let outline = try #require(outlines(in: vc.view).first), graph = try #require(outlines(in: vc.view).last)
            #expect(try await waitFor { !(outline.numberOfRows < 2 || graph.numberOfRows < 1) })
            vc.view.window?.setContentSize(NSSize(width: 320, height: 800))   // it took the panel's fitting size
            vc.view.layoutSubtreeIfNeeded()
            let changes = try #require(outline.enclosingScrollView).frame
            let rows = outline.rect(ofRow: outline.numberOfRows - 1).maxY
            let below = try #require(graph.enclosingScrollView).frame
            if let dragged {
                #expect(abs(below.height - dragged) < 1, "\(below) for \(dragged), changes \(changes)")
                #expect(changes.height > rows + 100, "\(changes.height) for \(rows) of rows")
            } else {
                #expect(abs(changes.height - rows) < 1, "\(changes.height) for \(rows) of rows")
                #expect(below.height > vc.view.bounds.height / 2, "\(below) in \(vc.view.bounds), changes \(changes)")
            }
        }
    }

    /// The divider over the graph goes where the pointer takes it, below a short list of changes too, and stays there:
    /// held to the changes' rows, it sprang back under them. Up, it stops under their rows, and coming back it is under
    /// the pointer again, not as far from it as the pointer went past.
    @Test func theGraphsDividerStaysWhereItIsLetGo() async throws {
        let kept = ["scm.graphHeight", "scm.collapsed"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) } }
        for (key, _) in kept { UserDefaults.standard.removeObject(forKey: key) }
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 800)
        vc.followWatches()
        let outline = try #require(outlines(in: vc.view).first), graph = try #require(outlines(in: vc.view).last)
        #expect(try await waitFor { !(outline.numberOfRows < 2 || graph.numberOfRows < 1) })
        let window = try #require(vc.view.window)
        window.setContentSize(NSSize(width: 320, height: 800))
        vc.view.layoutSubtreeIfNeeded()
        let bar = vc.graphBar
        func top() -> CGFloat { bar.convert(bar.bounds, to: nil).maxY }
        // How far the pointer moves from where it took the bar, and how far the bar's top goes.
        let from = top() - 5
        let cases: [(move: CGFloat, goes: CGFloat)] = [(-150, -150), (-40, -40), (200, 0), (-100, -100)]
        func press(_ type: NSEvent.EventType, _ y: CGFloat) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 100, y: y), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        bar.mouseDown(with: try press(.leftMouseDown, from))
        for row in cases {
            bar.mouseDragged(with: try press(.leftMouseDragged, from + row.move))
            vc.view.layoutSubtreeIfNeeded()
            #expect(abs(top() - (from + 5 + row.goes)) < 1, "moved \(row.move): the bar's top is at \(top())")
        }
        bar.mouseUp(with: try press(.leftMouseUp, from - 100))
        vc.reloadAll()   // a change on disk lays the panel out again
        #expect(try await waitFor { abs(top() - (from - 95)) < 1 }, "the bar's top is at \(top())")
    }

    /// When many changes become a few, the list shrinks to them in the window as it is: the window keeps its parts'
    /// sizes over weaker wishes, so a list that only asked for its rows' height stayed tall over two changes.
    @Test func aListThatShrinksGivesItsRoomToTheGraph() async throws {
        let kept = ["scm.graphHeight", "scm.collapsed"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) } }
        for (key, _) in kept { UserDefaults.standard.removeObject(forKey: key) }
        let names = (0..<12).map { "f\($0).txt" }
        let rig = try await AppRig(files: Dictionary(uniqueKeysWithValues: names.map { ($0, "a\n") }))
        defer { rig.done() }
        for name in names { try rig.write(name, "b\n") }
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 800)
        vc.followWatches()
        let outline = try #require(outlines(in: vc.view).first)
        #expect(try await waitFor(5) { !(outline.numberOfRows < 13) })
        vc.view.layoutSubtreeIfNeeded()
        // What the window does: it keeps a part's size at windowSizeStayPut, which beat the list's own wish (495).
        let changesView = try #require(outline.enclosingScrollView)
        let stays = changesView.heightAnchor.constraint(equalToConstant: changesView.frame.height)
        stays.priority = .windowSizeStayPut
        stays.isActive = true
        for name in names.dropFirst(2) { try rig.write(name, "a\n") }   // back as committed: two changes are left
        vc.reloadAll()   // what the folder's watch would do a moment later
        #expect(try await waitFor(5) { outline.numberOfRows == 3 })
        vc.view.layoutSubtreeIfNeeded()
        let changes = try #require(outline.enclosingScrollView), rows = outline.rect(ofRow: 2).maxY
        #expect(abs(changes.frame.height - rows) < 1, "\(changes.frame.height) for \(rows) of rows")
    }
}

/// A commit's branches and tags lead its line in the graph: the first (HEAD's branch first), then how many more, their
/// names in that badge's tooltip.
@MainActor @Test func aCommitsLineLeadsWithItsFirstBranchAndHowManyMore() {
    let v = CommitCell.badges(["origin/feat", "tag: v1", "HEAD -> main"], remotes: ["origin/feat"], ink: 0)
    #expect(v.count == 2 && v[0].toolTip == "main" && v[1].toolTip == "origin/feat\nv1")
    #expect(
        CommitCell.badges([], remotes: [], ink: 0).isEmpty
            && CommitCell.badges(["tag: v1"], remotes: [], ink: 0).count == 1)
}

/// Styled words in a narrow row stay on one line, cut short: a deleted file's struck-through name and a section's line
/// counts wrapped over three lines, because styled text drops a field's line break mode.
@MainActor @Test func styledWordsStayOnOneLineInANarrowRow() throws {
    let file = FileCell()
    file.show(
        FileChange(path: "Sources/Polish/Accessibility.swift", index: "D", worktree: "."), icon: NSImage(),
        letter: ("D", .systemRed), indent: SectionCell.indent, actions: [])
    let section = SectionCell()
    section.show(
        title: "Changes", count: 64, expanded: true, actions: [],
        detail: GitFolders.changes(added: 3600, removed: 412))
    let fields = [(file, "Accessibility.swift"), (section, "+3600 −412")].compactMap { cell, words in
        all(cell).compactMap { $0 as? NSTextField }.first { $0.stringValue == words }
    }
    #expect(fields.count == 2)
    for field in fields {
        let cell = try #require(field.cell)
        let wide = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 1000, height: 1000)).height
        let narrow = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 30, height: 1000)).height
        #expect(narrow == wide, "\(field.stringValue): \(narrow) tall for \(wide)")
    }
}

/// A commit's row says where it stands to the branch checked out: one a pull would bring is blue, with an arrow down
/// that says from where; another branch's, which neither a pull nor a push moves, is grey.
@MainActor @Test func aCommitsRowSaysWhetherAPullBringsIt() {
    let commit = GraphCommit(
        hash: "abc1234", parents: [], author: "a", date: 0, subject: "Fix login redirect", refs: [], lane: 0, top: [],
        bottom: [])
    let cases: [(place: CommitPlace, said: String?, color: NSColor)] = [
        (.branch, nil, .labelColor), (.incoming(from: "origin"), "On origin, not pulled yet", .textBlue),
        (.elsewhere, nil, .secondaryLabelColor)
    ]
    for row in cases {
        let cell = CommitCell()
        cell.show(commit, graphWidth: 14, isHead: false, pushed: true, place: row.place)
        let marks = all(cell).compactMap { $0 as? NSImageView }.filter { !$0.isHidden && $0.toolTip != nil }
        #expect(marks.map(\.toolTip) == (row.said.map { [$0] } ?? []), "\(row.place)")
        let subject = all(cell).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Fix login redirect" }
        #expect(subject?.textColor == row.color, "\(row.place)")
    }
}

/// VoiceOver reads a changed file's letter as a word, in Source Control's list and in Files' tree: a bare "M" is read
/// as a letter. Every letter a file can show has a word of its own.
@MainActor @Test func aChangedFilesLetterIsReadAsAWord() {
    func fields(_ view: NSView) -> [NSTextField] {
        ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
    }
    func said(_ cell: NSView, _ letter: String) -> String? {
        fields(cell).first { $0.stringValue == letter }?.accessibilityLabel()
    }
    let files: [(index: String, worktree: String, word: String)] = [
        (".", "M", "Modified"), ("A", ".", "Added"), ("D", ".", "Deleted"), ("R", ".", "Renamed"),
        ("C", ".", "Copied"), ("?", "?", "Untracked"), ("U", "U", "Conflicted")
    ]
    for (index, worktree, word) in files {
        let file = FileChange(path: "f.txt", index: index, worktree: worktree)
        let letter = file.letter(inWorktree: index == ".")
        let row = FileCell()
        row.show(file, icon: NSImage(), letter: (letter, .gitLetter(letter)), indent: 0, actions: [])
        #expect(said(row, letter) == word)
        let inTree = FileRowCell()
        inTree.show("f.txt", icon: NSImage(), badge: file.badge, dimmed: false)
        #expect(said(inTree, file.badge.0) == gitLetterWord(file.badge.0))
    }
}

extension AppOfItsOwn {
    /// VoiceOver reads a section's header as a button that says whether a press expands or collapses it, as a
    /// `SectionHeading` does, and its press folds the section as a click does.
    @Test func aSectionsHeaderIsAButtonToVoiceOver() async throws {
        // The press folds Changes in the defaults, which the tests after this one read.
        let kept = UserDefaults.standard.object(forKey: "scm.collapsed")
        defer { UserDefaults.standard.set(kept, forKey: "scm.collapsed") }
        UserDefaults.standard.removeObject(forKey: "scm.collapsed")
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.followWatches()
        let outline = try #require(outlines(in: vc.view).first)
        func section() -> SectionCell? {
            (0..<outline.numberOfRows).lazy.compactMap { outline.view(atColumn: 0, row: $0, makeIfNecessary: true) }
                .compactMap { $0 as? SectionCell }.first
        }
        #expect(try await waitFor { outline.numberOfRows > 1 })
        let open = try #require(section())
        #expect(open.isAccessibilityElement() && open.accessibilityRole() == .button)
        #expect(open.accessibilityLabel() == "Changes" && open.accessibilityHelp() == "Collapse")
        #expect(open.accessibilityPerformPress())
        #expect(try await waitFor { outline.numberOfRows == 1 })   // folded: only its header is left
        #expect(section()?.accessibilityHelp() == "Expand")
    }
}

/// Only a pull that stopped on conflicts goes to the agent; a push's or a fetch's failure, and a pull's for another
/// reason, are left to the caller.
@MainActor @Test func onlyAPullStoppedOnConflictsIsOfferedToTheAgent() {
    _ = NSApplication.shared   // the banner that offers it looks for a window
    let app = AppModel(builtins: [])
    for (ops, error, offered) in [
        ([.pull], "CONFLICT (content): Merge conflict in a.txt", true),
        ([.pull, .push], "Automatic merge failed; fix conflicts", true),
        ([.pull], "fatal: couldn't find remote ref", false),
        ([.push], "conflict", false), ([.fetch], "conflict", false)
    ] as [([GitRemoteOp.Step], String, Bool)] {
        #expect(GitSync.offerConflicts(app, error, ops, "w") == offered)
    }
}
