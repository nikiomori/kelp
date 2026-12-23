import AppKit
import Core
import Daemon
import DesignKit
import EditorKit
import Foundation
import GitKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinActivity
@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@testable import KelpApp
@testable import KelpKit

@MainActor private func buttons(in v: NSView) -> [NSButton] {
    ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(buttons)
}
/// The line a diff row shows, inline or side by side (the new side's when it has both).
private func shown(_ r: ReviewRow) -> DiffLine? {
    switch r {
    case .diff(.line(_, let l)): l
    case .diff(.pair(_, let l, let r)): r ?? l
    default: nil
    }
}
@MainActor private func tables(in v: NSView) -> [NSTableView] {
    ((v as? NSTableView).map { [$0] } ?? []) + v.subviews.flatMap(tables)
}
/// Every cell of every table, made as a window on screen would (offscreen, tables make none until asked).
@MainActor private func cells(in v: NSView) -> [NSView] {
    tables(in: v).flatMap { t in
        (0..<t.numberOfRows).flatMap { r in
            (0..<t.numberOfColumns).compactMap { t.view(atColumn: $0, row: r, makeIfNecessary: true) }
        }
    }
}

/// A review of `text` (as git prints a diff) with `comments`, put in place as a read would, with no daemon or
/// repository: for what only the rows decide.
@MainActor private func review(_ text: String, comments: [DiffComment] = [], in bare: BareApp) -> DiffViewController {
    let vc = DiffViewController(app: bare.app)
    vc.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
    vc.worktreeId = bare.workspace.id
    vc.diffs = Git.parseDiff(text)
    vc.notes.saved = comments
    vc.rows = DiffRows.reviewRows(vc.diffs, comments: comments, sideBySide: vc.sideBySide, hideFileRows: false)
    vc.files.reloadData()
    vc.table.reloadData()
    return vc
}
/// Git's diff of a file whose line `at` went from `old` to `new`.
private func changed(_ path: String, at line: Int = 1, _ old: String, _ new: String) -> String {
    """
    diff --git a/\(path) b/\(path)
    --- a/\(path)
    +++ b/\(path)
    @@ -\(line) +\(line) @@
    -\(old)
    +\(new)

    """
}

/// The diff of one file as the user sees it, against a real daemon and repository: its Stage buttons stage that hunk
/// and only that one.
extension AppOfItsOwn {
    /// A line fixed in the diff goes into the file as shown; one an agent changed since is left alone.
    @Test func aLineFixedInTheDiffIsWrittenOnlyOverWhatWasShown() async throws {
        let rig = try await AppRig(files: ["f.txt": "one\ntwo\n"])
        defer { rig.done() }
        try rig.write("f.txt", "one\ntpyo\n")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.showFile("f.txt", source: .unstaged, commit: nil)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        await vc.write("typo", over: "tpyo", path: "f.txt", line: 2)
        #expect(try String(contentsOfFile: rig.repo + "/f.txt", encoding: .utf8) == "one\ntypo\n")
        await vc.write("again", over: "tpyo", path: "f.txt", line: 2)
        #expect(try String(contentsOfFile: rig.repo + "/f.txt", encoding: .utf8) == "one\ntypo\n")
    }

    /// ⌘F finds lines across the diff and steps through them round; ⌥↓ says which change of how many it is on.
    @Test func aDiffIsSearchedAndSteppedThrough() async throws {
        let lines = (1...40).map { "line \($0)" }
        let rig = try await AppRig(files: ["f.txt": lines.joined(separator: "\n") + "\n"])
        defer { rig.done() }
        var changed = lines
        changed[2] = "top Change"
        changed[35] = "bottom change"
        try rig.write("f.txt", changed.joined(separator: "\n") + "\n")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.showFile("f.txt", source: .unstaged, commit: nil)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        let typed = vc.search("CHANGE")   // any case, looked for off the main thread
        vc.search("CHANGE", step: false)   // a reload's meanwhile (a git or theme change): it still goes to the first
        await typed.value
        #expect(vc.find.rows.count == 2 && vc.find.at == 0 && vc.table.selectedRow == vc.find.rows[0])
        vc.stepFind(next: true)
        vc.stepFind(next: true)
        #expect(vc.find.at == 0)   // round to the first
        vc.stepFind(next: false)
        #expect(vc.find.at == 1)
        vc.table.deselectAll(nil)
        vc.nextChange()
        vc.nextChange()
        #expect(vc.position.stringValue == "Change 2 of 2")
        await vc.search("").value
        #expect(vc.find.rows.isEmpty)
    }

    /// A file's Viewed box marks it read and counts what's left; the mark is kept in the state of the workspace.
    @Test func aFileMarkedViewedCountsAsRead() async throws {
        let bare = BareApp()
        let vc = review(changed("a.txt", "a", "a2") + changed("b.txt", "b", "b2"), in: bare)
        try #require(vc.diffs.count == 2)
        let box = vc.viewedBox(0)
        box.state = .on
        click(box)
        click(box)   // a click flips it: off, then on again
        #expect(vc.status.stringValue.contains("1 of 2 left"))
        #expect(try await waitFor { !bare.app.uiState.strings(ViewedFiles.key(bare.workspace.id)).isEmpty })
        #expect(bare.app.uiState.strings(ViewedFiles.key(bare.workspace.id)).count == 1)
    }

    /// The unchanged lines between two changes open in place with a click on their capsule.
    @Test func aGapBetweenChangesOpensInPlace() async throws {
        let lines = (1...40).map { "line \($0)" }
        let rig = try await AppRig(files: ["f.txt": lines.joined(separator: "\n") + "\n"])
        defer { rig.done() }
        var changed = lines
        changed[2] = "top"
        changed[35] = "bottom"
        try rig.write("f.txt", changed.joined(separator: "\n") + "\n")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        guard
            case .diff(.gap(let f, let from, let n, _))? = vc.rows.first(where: {
                if case .diff(.gap) = $0 { true } else { false }
            })
        else {
            Issue.record("no gap")
            return
        }
        let gap = try #require(vc.rows.firstIndex { if case .diff(.gap) = $0 { true } else { false } })
        for id in ["on", "nn"] {   // a fill in the number columns alone stood as a block beside the capsule
            let column = try #require(vc.table.tableColumns.first { $0.identifier.rawValue == id })
            let cell = try #require(vc.tableView(vc.table, viewFor: column, row: gap) as? NSTextField)
            #expect(!cell.drawsBackground, "\(id)")
        }
        let button = try #require(vc.gapRow(file: f, from: from, lines: n, context: "").subviews.first as? NSButton)
        click(button)
        #expect(
            try await waitFor { !vc.rows.contains(where: { if case .diff(.gap) = $0 { true } else { false } }) })
        #expect(!vc.rows.contains { if case .diff(.gap) = $0 { true } else { false } })
        #expect(vc.rows.contains { shown($0)?.text == "line 20" && shown($0)?.kind == .context })
    }

    /// The file list is as wide for its letters at any text size: a name whole at Normal isn't cut at Larger.
    @Test(arguments: [nil, "larger"]) func theFileListGrowsWithTheText(textSize: String?) throws {
        TextSize.apply(textSize)   // for every view of the app, so nothing here waits while it is set
        defer { TextSize.apply(nil) }
        let app = AppModel()
        app.workbench.inspectorDocked = false   // Source Control beside the diff would stand in for the list
        let vc = DiffViewController(app: app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = vc.view
        let list = try #require(vc.fileList)
        func width() -> CGFloat {
            vc.view.layoutSubtreeIfNeeded()
            return list.frame.width
        }
        #expect(width() == TextSize.of(160))
        for docked in [true, false] {   // Source Control opens beside it and closes again
            app.workbench.inspectorPanel = "git.changes"
            app.workbench.inspectorDocked = docked
            vc.placeFileList()
            #expect(list.isHidden == docked)
        }
        #expect(width() == TextSize.of(160), "it comes back as wide")
    }

    /// A selection across two files comments on the first file's lines only: its range never takes another file's numbers.
    @Test func aCommentStaysInOneFile() throws {
        let vc = review(changed("a.txt", at: 5, "five", "FIVE") + changed("b.txt", "one", "ONE"), in: BareApp())
        let a = try #require(vc.rows.firstIndex { shown($0)?.text == "FIVE" }),
            b = try #require(vc.rows.firstIndex { shown($0)?.text == "ONE" })
        vc.table.selectRowIndexes([a, b], byExtendingSelection: false)
        vc.openDraft()
        #expect(
            vc.notes.draft?.file == "a.txt" && vc.notes.draft?.start == 5 && vc.notes.draft?.end == 5
                && vc.notes.draft?.quote == "FIVE")
    }

    /// A comment is written in a card under its line, which a new read of the diff keeps, and ⌘↩'s button saves.
    @Test func aCommentIsWrittenInACardUnderItsLine() async throws {
        let rig = try await AppRig(files: ["f.txt": "one\ntwo\n"])
        defer { rig.done() }
        try rig.write("f.txt", "one\nTWO\n")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        let at = try #require(vc.rows.firstIndex { shown($0)?.text == "TWO" })
        #expect(vc.changes.map(\.path) == ["f.txt"])   // the files' letters come with the diff
        vc.openDraft(at: at)
        #expect(vc.rows[at + 1] == .draft)
        // The table shows the card, not only its rows, and it's ready to type in.
        try #require(vc.table.numberOfRows == vc.rows.count)
        let card = vc.table.view(atColumn: 0, row: at + 1, makeIfNecessary: true)
        #expect(card != nil && card === vc.notes.draft?.card)
        let editor = try #require(vc.notes.draft?.field.currentEditor())
        #expect(vc.view.window?.firstResponder === editor)
        vc.notes.draft?.field.stringValue = "why upper case?"
        await vc.load()   // an agent's change read again: the card and its text stay under the line
        // Found again: a window that narrowed meanwhile shows one column, where the line is a row further down.
        let now = try #require(vc.rows.firstIndex { shown($0)?.text == "TWO" })
        #expect(vc.rows[now + 1] == .draft && vc.notes.draft?.field.stringValue == "why upper case?")
        let save = try #require(buttons(in: vc.draftCard()).first { $0.keyEquivalent == "\r" })
        click(save)
        #expect(try await waitFor { vc.rows.contains(where: { if case .comment = $0 { true } else { false } }) })
        #expect(vc.notes.draft == nil && !vc.rows.contains(.draft))
        let line = try #require(vc.rows.firstIndex { shown($0)?.text == "TWO" })   // read again: found again
        #expect(vc.rows[line + 1] == .comment(vc.notes.saved[0]) && vc.notes.saved[0].text == "why upper case?")
    }

    /// Findings are picked: Space on a selected comment leaves it out of Send to Agent, and its box says so.
    @Test func findingsArePickedBeforeTheyGo() throws {
        let bare = BareApp()
        let comments = ["first", "second"].map {
            DiffComment(worktreeId: bare.workspace.id, file: "f.txt", startLine: 2, endLine: 2, quote: "", text: $0)
        }
        let vc = review(changed("f.txt", at: 2, "two", "TWO"), comments: comments, in: bare)
        #expect(vc.picked.count == 2)
        let at = try #require(vc.rows.firstIndex { if case .comment = $0 { true } else { false } })
        vc.table.selectRowIndexes([at], byExtendingSelection: false)
        #expect(vc.flipSelectedComment())
        #expect(vc.picked.count == 1)
        guard case .comment(let c) = vc.rows[at] else {
            Issue.record("row \(at) is no comment any more")
            return
        }
        let box = try #require(buttons(in: vc.commentRow(c)).first { $0.title.isEmpty })
        #expect(box.state == .off)
    }

    /// The reviewer is pointed at exactly what the diff shows: its source's own git command, run in the workspace as
    /// the reviewer would, prints that change, and staged shows nothing until something is.
    @Test func aReviewCoversWhatTheDiffShows() async throws {
        let rig = try await AppRig(files: ["f.txt": "one\n"])
        defer { rig.done() }
        try rig.write("f.txt", "two\n")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        func shown() throws -> String {
            let command = vc.reviewScope(rig.workspace.id).1
            let out = try Subprocess.output(
                ["/bin/sh", "-c", command], cwd: rig.repo, env: ProcessInfo.processInfo.environment, timeLimit: 30)
            return String(decoding: out, as: UTF8.self)
        }
        #expect(try shown().contains("+two"))   // all of the changes
        vc.sourcePicked = .staged
        #expect(try !shown().contains("+two"))
        try rig.git("add", "f.txt")
        #expect(try shown().contains("+two"))
        try rig.git("checkout", "-qb", "review")
        try rig.git("commit", "-qm", "two")
        vc.sourcePicked = .branch
        #expect(try shown().contains("+two"))   // committed on the branch, since its base
        let menu = try #require(vc.reviewPop.menu)
        vc.reviewItems(menu)
        #expect(menu.numberOfItems >= 2)   // the title, then the agents (or why there are none)
    }

    @Test func aHunksStageButtonStagesThatHunk() async throws {
        let lines = (1...40).map { "line \($0)" }
        let rig = try await AppRig(files: ["f.txt": lines.joined(separator: "\n") + "\n"])
        defer { rig.done() }
        var changed = lines
        changed[2] = "top change"
        changed[35] = "bottom change"   // two hunks, far apart
        try rig.write("f.txt", changed.joined(separator: "\n") + "\n")
        let wt = rig.workspace, repo = rig.repo
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.showFile("f.txt", source: .unstaged, commit: nil)
        vc.show(worktree: wt.id)
        await vc.load()
        vc.view.layoutSubtreeIfNeeded()
        func stageButtons() -> [NSButton] {
            cells(in: vc.view).flatMap(buttons).filter { $0.action.map(NSStringFromSelector) == "hunkAction:" }
        }
        try await waitFor(2.5) {
            vc.view.layoutSubtreeIfNeeded()
            return stageButtons().count >= 2
        }
        let stage = stageButtons()
        try #require(stage.count == 2, "\(stage.count) stage buttons")
        click(stage[1])   // the second hunk: "bottom change"
        var cached = ""
        #expect(
            try await waitFor {
                cached = try Git.run(["diff", "--cached"], cwd: repo, remotes: .none)
                return !cached.isEmpty
            })
        #expect(cached.contains("+bottom change") && !cached.contains("+top change"))
    }
}

/// A folder Files can't list (moved away under Kelp, git refusing it) says why where the tree would be: it used to be
/// an empty tree, the same as an empty folder.
extension AppOfItsOwn {
    @Test func theFilesPanelSaysWhyItShowsNoFiles() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        try FileManager.default.removeItem(atPath: rig.repo)   // moved away: nothing can list it now
        let panel = FilesPanel(app: rig.app)
        rig.show(panel, 300, 500)
        await withCheckedContinuation { k in panel.reloadTree { k.resume() } }
        @MainActor func labels(_ v: NSView) -> [NSTextField] {
            ((v as? NSTextField).map { [$0] } ?? []) + v.subviews.flatMap(labels)
        }
        let said = labels(panel.view).filter { !$0.isHidden && $0.stringValue.contains("Couldn’t List the Files") }
        #expect(said.count == 1, "\(labels(panel.view).map(\.stringValue))")
    }
}

/// The review reads its diff once at a time: a burst of git events makes one more read, not one each; and an event
/// that moves nothing the diff is read from (a fetch changing ahead/behind) reads nothing.
extension AppOfItsOwn {
    @Test func gitEventsReadTheReviewOnceAtATimeAndOnlyWhenItsBasisMoved() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        try rig.write("f.txt", "b\n")
        let wid = rig.workspace.id, vc = DiffViewController(app: rig.app)
        defer { rig.app.latest(GitEvent.self).byKey[wid] = nil }
        rig.show(vc, 900, 700)
        let head = BranchInfo(
            current: "main", head: "abc1234", local: ["main"], remote: [], upstream: "origin/main", ahead: 0, behind: 0,
            merging: false)
        let e = GitEvent(
            worktree: wid, changes: [FileChange(path: "f.txt", index: ".", worktree: "M")], branches: head,
            stats: LineStats(added: [.code: 1], removed: [.code: 1]))
        rig.app.land(e)
        vc.show(worktree: wid)
        await vc.load()
        var reads = vc.loads.reads
        for _ in 0..<10 { vc.reload() }
        await vc.load()
        #expect((1...2).contains(vc.loads.reads - reads), "\(vc.loads.reads - reads) reads")   // eleven asked: one read, or one more after it

        reads = vc.loads.reads
        var fetched = e
        fetched.branches?.behind = 3
        rig.app.land(fetched)
        vc.gitChanged(fetched)
        await mainActorTurns()   // a read the event began (reload's task, then load's) would have counted by now
        #expect(vc.loads.reads == reads)
        var edited = fetched
        edited.stats = LineStats(added: [.code: 2], removed: [.code: 1])
        rig.app.land(edited)
        vc.gitChanged(edited)
        #expect(try await waitFor { vc.loads.reads != reads })   // a busy runner took over 300 ms
        #expect(vc.loads.reads == reads + 1)
    }

    /// A read that answers the diff on screen again colours nothing again; a changed one is coloured.
    @Test func theSameDiffIsntColouredAgain() async throws {
        let rig = try await AppRig(files: ["f.swift": "let a = 1\n"])
        defer { rig.done() }
        try rig.write("f.swift", "let a = 2\n")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        let coloured = vc.loads.colourings
        #expect(!vc.syntax.isEmpty)
        vc.reload()
        await vc.load()
        #expect(vc.loads.colourings == coloured && !vc.syntax.isEmpty)
        try rig.write("f.swift", "let a = 3\n")
        vc.reload()
        await vc.load()
        #expect(vc.loads.colourings == coloured + 1)
    }

    /// A file past one file's share of a review is listed, says it's too large, and opens on its own.
    @Test func aFileTooLargeForTheReviewOffersItsOwnTab() {
        let vc = review(changed("f.txt", "a", "b"), in: BareApp())
        vc.diffs.append(FileDiff(path: "big.lock", header: "", hunks: [], binary: false, tooLarge: true))
        vc.rows = DiffRows.reviewRows(vc.diffs, comments: [], sideBySide: vc.sideBySide, hideFileRows: false)
        vc.table.reloadData()
        vc.view.layoutSubtreeIfNeeded()
        let open = cells(in: vc.view).flatMap(buttons).filter { $0.title == "Open Changes" }
        #expect(open.count == 1)
    }
}

/// A diff's menus offer what the row under the pointer can take: nothing on a plain line, one state on a comment, and
/// Stage or Unstage as the file stands.
extension AppOfItsOwn {
    @Test func aDiffsMenusOfferOnlyWhatTheRowCanTake() throws {
        let bare = BareApp()
        let why = DiffComment(
            worktreeId: bare.workspace.id, file: "f.txt", startLine: 1, endLine: 1, quote: "changed", text: "why")
        let vc = review(
            changed("f.txt", "one", "changed") + changed("g.txt", "two", "changed"), comments: [why], in: bare)
        vc.changes = [
            FileChange(path: "f.txt", index: ".", worktree: "M"), FileChange(path: "g.txt", index: "M", worktree: ".")
        ]

        func fileItems(_ path: String) throws -> [String] {
            let m = NSMenu()
            vc.fileMenu(m, row: try #require(vc.diffs.firstIndex { $0.path == path }))
            return m.items.map(\.title)
        }
        #expect(try fileItems("f.txt") == ["Stage", "", "Open File", "Copy Path"])
        #expect(try fileItems("g.txt") == ["Unstage", "", "Open File", "Copy Path"])
        vc.fileMenu(NSMenu(), row: -1)

        func lineItems(_ row: Int) -> [String] {
            let m = NSMenu()
            vc.lineMenu(m, row: row)
            return m.items.map(\.title)
        }
        let comment = try #require(vc.rows.firstIndex { if case .comment = $0 { true } else { false } })
        #expect(lineItems(comment) == ["Mark Resolved"])
        let plain = try #require(vc.rows.indices.first { $0 != comment })
        #expect(lineItems(plain).isEmpty)
        let line = try #require(
            vc.rows.firstIndex {
                if case .diff(.line) = $0 { true } else if case .diff(.pair) = $0 { true } else { false }
            })
        #expect(lineItems(line).contains("Add Comment…"))
        // Send to Agent comes with the key that does it from the keyboard, as it stands.
        _ = NSApplication.shared   // reload applies the theme to NSApp
        bare.app.extensions.reload()
        let added = try #require(vc.rows.indices.first { vc.shownLine($0)?.1.newLine != nil })
        let m = NSMenu()
        vc.lineMenu(m, row: added)
        let send = try #require(m.items.first { $0.title == "Send to Agent" })
        #expect(
            KeyBindings.display(KeySpec(key: send.keyEquivalent, mods: .init(send.keyEquivalentModifierMask))) == "⌥⌘↩")
        // The diff answers ⌥⌘↩ through its tab, and only with lines selected.
        vc.table.deselectAll(nil)
        #expect(!vc.sendSelectionToAgent())
        vc.table.selectRowIndexes([added], byExtendingSelection: false)
        #expect(vc.sendSelectionToAgent())
        // A line only removed is sent too, by the number it had: its menu has Send to Agent, and the key answers.
        let deletion = review(
            "diff --git a/h.txt b/h.txt\n--- a/h.txt\n+++ b/h.txt\n@@ -1,2 +1 @@\n keep\n-gone\n", in: bare)
        let removed = try #require(
            deletion.rows.indices.first { deletion.shownLine($0).map { $0.1.newLine == nil } == true })
        let menu = NSMenu()
        deletion.lineMenu(menu, row: removed)
        #expect(menu.items.contains { $0.title == "Send to Agent" })
        deletion.table.selectRowIndexes([removed], byExtendingSelection: false)
        #expect(deletion.sendSelectionToAgent())
    }
}

/// What a diff's selection names for an agent: one file's lines by the numbers the file has now, and removed lines by
/// the numbers they had before, said to be those; with nothing selected, nothing (a beep).
@MainActor @Test func aDiffsSelectionNamesItsLinesNewAndRemoved() {
    func line(_ old: Int?, _ new: Int?) -> DiffLine {
        DiffLine(kind: new == nil ? .del : old == nil ? .add : .context, text: "x", oldLine: old, newLine: new)
    }
    let cases: [([(String, DiffLine)], String?)] = [
        ([("a", line(nil, 44)), ("a", line(nil, 45))], "a:44-45"),
        (
            [("a", line(43, nil)), ("a", line(nil, 44)), ("a", line(nil, 45))],
            "a:44-45 (and removed line 43 of the file before this change)"
        ),
        ([("a", line(43, nil))], "a (removed line 43 of the file before this change)"),
        ([("a", line(10, nil)), ("a", line(11, nil))], "a (removed lines 10-11 of the file before this change)"),
        ([("a", line(10, 12)), ("b", line(nil, 3))], "a:12-12"),
        ([("a", line(7, nil)), ("b", line(8, nil))], "a (removed line 7 of the file before this change)"),
        ([], nil)
    ]
    for (shown, text) in cases {
        let got = DiffViewController.agentLines(shown).map { file, lines, note in
            file + (lines.map { ":\($0.lowerBound)-\($0.upperBound)" } ?? "") + note
        }
        #expect(got == text)
    }
}

/// A minified line in a diff: a text field takes seconds over a megabyte, and its captures would pile up.
@MainActor @Test func aVeryLongDiffLineIsCutAndLeftUncolored() {
    let long = "let a = 1; " + String(repeating: "x", count: Highlighter.maxColored)
    let lines = [
        DiffLine(kind: .add, text: "let a = 1;", newLine: 1), DiffLine(kind: .add, text: long, newLine: 2)
    ]
    let d = [
        FileDiff(
            path: "a.js", header: "", hunks: [Hunk(header: "@@", oldStart: 1, newStart: 1, lines: lines)],
            binary: false)
    ]
    let spans = DiffColors.spans(d, grammars: DiffColors.grammars(d))
    #expect(spans["0:n:1"]?.isEmpty == false)
    #expect(spans["0:n:2"]?.isEmpty != false)
    #expect(DiffViewController.shown("short") == "short")
    #expect(DiffViewController.shown(String(repeating: "y", count: 30_000)).utf16.count == 20_001)
}

/// A diff colours as the editor does: each side parsed whole, a capture cut at line ends, a removed line from the old side.
@MainActor @Test func aDiffIsColoredByTheEditorsGrammar() {
    let lines = [
        DiffLine(kind: .context, text: "let a = \"x\"", oldLine: 1, newLine: 1),
        DiffLine(kind: .del, text: "var b = 1", oldLine: 2),
        DiffLine(kind: .add, text: "/* one", newLine: 2), DiffLine(kind: .add, text: "two */", newLine: 3)
    ]
    let d = [
        FileDiff(
            path: "a.swift", header: "", hunks: [Hunk(header: "@@", oldStart: 1, newStart: 1, lines: lines)],
            binary: false)
    ]
    let spans = DiffColors.spans(d, grammars: DiffColors.grammars(d))
    #expect(spans["0:n:1"]?.contains { $0.name == "string" && $0.range.location == 8 } == true)
    #expect(
        spans["0:o:2"]?.contains { $0.name.hasPrefix("keyword") && $0.range == NSRange(location: 0, length: 3) } == true
    )
    #expect(spans["0:n:2"]?.contains { $0.name == "comment" && $0.range == NSRange(location: 0, length: 6) } == true)
    #expect(spans["0:n:3"]?.contains { $0.name == "comment" && $0.range == NSRange(location: 0, length: 6) } == true)
    #expect(spans["0:o:1"] == nil)   // an unchanged line once, from the new side
    #expect(
        DiffColors.grammars([FileDiff(path: "notes.unknownext", header: "", hunks: d[0].hunks, binary: false)]).isEmpty)
}

/// A wrapped line goes on under its code, past the marker and the line's own indent (tabs every four columns).
@Test func aWrappedDiffLineKeepsItsIndent() {
    #expect(DiffViewController.indent("+ ", "    x") == 6)
    #expect(DiffViewController.indent("+ ", "\tx") == 4)
    #expect(DiffViewController.indent(" ", "\t\t x") == 9)
    #expect(DiffViewController.indent("- ", "x  ") == 2)
}

/// A diff's plain code is the colour of the editor's text, so a file reads the same in both tabs under any theme.
@MainActor @Test func aDiffsPlainTextIsTheEditorsTextColour() {
    let text = Highlighter.attributed("let a = 1", spans: [], from: 0, font: CodeEditor.font, colors: [:])
    #expect(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == CodeEditor.page.text)
}
