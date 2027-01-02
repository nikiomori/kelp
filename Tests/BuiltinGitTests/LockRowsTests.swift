import AppKit
import Core
import DesignKit
import Foundation
import GitKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit

private func change(_ name: String, _ old: String?, _ new: String?, _ chosen: Bool? = false) -> PackageChange {
    PackageChange(name: name, old: old, new: new, chosen: chosen)
}
private let react = change("react", "18.3.1", "19.1.0", true), clsx = change("clsx", nil, "2.1.1")
private let pad = change("left-pad", "1.3.0", "1.3.0")

@Test func packagesStandInTheirGroups() {
    #expect(
        LockRow.build([pad, react, clsx], whole: false) == [
            .bar(lines: false), .package(pad), .group(chosen: true), .package(react), .group(chosen: false),
            .package(clsx)
        ])
    let unknown = change("grdb", "7.1.0", "7.2.0", nil)   // Package.resolved doesn't say what was asked for
    #expect(LockRow.build([unknown], whole: false) == [.bar(lines: false), .package(unknown)])
}

@Test(arguments: [
    (12, false, 12, nil), (13, false, 13, nil), (14, false, 12, 2), (47, false, 12, 35), (47, true, 47, nil)
])
func manyPackagesShowTheFirstOnes(count: Int, whole: Bool, shown: Int, more: Int?) {
    let rows = LockRow.build((0..<count).map { change("p\($0)", "1.0.0", "1.0.1") }, whole: whole)
    #expect(rows.count { if case .package = $0 { true } else { false } } == shown)
    #expect(rows.last == more.map { .more($0) } || more == nil)
    #expect(rows.contains { if case .more = $0 { true } else { false } } == (more != nil))
}

@MainActor @Test func theBarCountsWhatHappened() {
    let all = [pad, react, clsx, change("a", "1.0.0", nil), change("b", "1.0.0", nil)]
    #expect(DiffViewController.lockCounts(all) == "1 changed without a new version · 1 updated · 1 added · 2 removed")
    #expect(DiffViewController.lockCounts([react]) == "1 updated")
}

private let line = DiffLine(kind: .add, text: "\"react\"", oldLine: nil, newLine: 7)
private let lockDiff = FileDiff(
    path: "package-lock.json", header: "diff --git a/package-lock.json b/package-lock.json",
    hunks: [Hunk(header: "@@ -7 +7 @@", oldStart: 7, newStart: 7, lines: [line])], binary: false)

/// No open comment is lost, whichever way the file is shown.
@Test func commentsOnALockFileStandWhereTheyBelong() {
    func comment(_ line: Int, _ quote: String) -> DiffComment {
        DiffComment(worktreeId: "w", file: "package-lock.json", startLine: line, endLine: line, quote: quote, text: "t")
    }
    let onReact = comment(0, react.summary), past = comment(0, "react 17.0.0 → 18.3.1"), onLine = comment(7, "")
    func rows(_ locks: LockDiffs) -> [ReviewRow] {
        DiffRows.reviewRows(
            [lockDiff], comments: [onReact, past, onLine], sideBySide: false, hideFileRows: true, locks: locks)
    }
    var locks = LockDiffs(read: ["package-lock.json": .init(key: "", changes: [react])])
    #expect(
        rows(locks) == [
            .diff(.lock(file: 0, .bar(lines: false))), .comment(past), .comment(onLine),
            .diff(.lock(file: 0, .group(chosen: true))), .diff(.lock(file: 0, .package(react))), .comment(onReact)
        ])
    let hunk = [ReviewRow.diff(.hunk(file: 0, index: 0, header: "@@ -7 +7 @@"))]
    let code = [ReviewRow.diff(.line(file: 0, line)), .comment(onLine)]
    locks.lines = ["package-lock.json"]
    #expect(rows(locks) == [.diff(.lock(file: 0, .bar(lines: true))), .comment(onReact), .comment(past)] + hunk + code)
    locks.read = ["package-lock.json": .init(key: "", changes: [])]   // it can't be read any more
    #expect(rows(locks) == hunk + [.comment(onReact), .comment(past)] + code)
}

/// A lock file too large for its lines still says which packages changed.
@Test func aHugeLockFileShowsItsPackages() {
    var huge = lockDiff
    (huge.hunks, huge.tooLarge) = ([], true)
    var locks = LockDiffs(read: ["package-lock.json": .init(key: "", changes: [react])])
    func rows() -> [DiffRow] { DiffRows.build([huge], sideBySide: false, locks: locks) }
    #expect(rows().last == .lock(file: 0, .package(react)))
    locks.lines = ["package-lock.json"]
    #expect(rows().last == .tooLarge(path: "package-lock.json"))
}

extension AppOfItsOwn {
    /// The whole way: packages in place of lines, the lines and back, a comment on a package, staging, and a new
    /// version on disk.
    @Test func aLockFileShowsItsPackagesInTheDiff() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let file = URL(fileURLWithPath: rig.repo + "/package-lock.json")
        func write(_ version: String) throws {
            try """
            {"lockfileVersion": 3, "packages": {
              "": {"dependencies": {"react": "*"}},
              "node_modules/react": {"version": "\(version)", "integrity": "sha512-\(version)"}
            }}
            """.write(to: file, atomically: true, encoding: .utf8)
        }
        try write("18.3.1")
        try rig.git("add", ".")
        try rig.git("commit", "-qm", "lock")
        try write("19.1.0")
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 1000, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        func row(_ wanted: LockRow) -> Int? { vc.rows.firstIndex(of: .diff(.lock(file: 0, wanted))) }
        func press(_ title: String) throws {
            let buttons = vc.table.allSubviews(of: NSButton.self)
            click(try #require(buttons.first { $0.title == title }, "no \(title)"))
        }
        let package = try #require(row(.package(react)))
        #expect(
            row(.bar(lines: false)) != nil && !vc.rows.contains { if case .diff(.hunk) = $0 { true } else { false } })

        vc.table.layoutSubtreeIfNeeded()
        try press("Show Lines")
        #expect(try await waitFor { row(.bar(lines: true)) != nil })
        #expect(vc.rows.indices.contains { vc.shownLine($0) != nil })
        await vc.load()   // an agent at work: what was chosen stays
        #expect(row(.bar(lines: true)) != nil)
        vc.table.layoutSubtreeIfNeeded()
        try press("Show Packages")
        #expect(try await waitFor { row(.package(react)) == package })

        // Under the pointer the "+" takes the letter's place, and starts the comment.
        vc.table.layoutSubtreeIfNeeded()
        let shown = try #require(vc.table.rowView(atRow: package, makeIfNecessary: true) as? DiffLineRowView)
        let pointer = try #require(
            NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil,
                subtype: 0, data1: 0, data2: 0))
        shown.mouseEntered(with: pointer)
        let plus = try #require(shown.subviews.compactMap { $0 as? IconButton }.first)
        #expect(!plus.isHidden && plus.toolTip == "Comment on This Package" && shown.letter?.alphaValue == 0)
        shown.mouseExited(with: pointer)
        #expect(plus.isHidden && shown.letter?.alphaValue == 1)
        shown.onPlus?()
        try #require(vc.table.numberOfRows == vc.rows.count)
        #expect(vc.rows.dropFirst(package + 1).first == .draft)
        vc.notes.draft?.field.stringValue = "Do we need it?"
        vc.saveDraft()
        #expect(try await waitFor { vc.notes.saved.first?.text == "Do we need it?" })
        #expect(vc.notes.saved.first?.quote == "react 18.3.1 → 19.1.0" && vc.notes.saved.first?.endLine == 0)
        #expect(vc.rows.dropFirst(package + 1).first == .comment(try #require(vc.notes.saved.first)))

        try write("19.2.0")
        await vc.load()
        #expect(row(.package(change("react", "18.3.1", "19.2.0", true))) != nil)

        vc.table.layoutSubtreeIfNeeded()
        try press("Stage")
        #expect(
            try await waitFor {
                try Git.run(["diff", "--cached", "--name-only"], cwd: rig.repo, remotes: .none).contains(
                    "package-lock.json")
            })
    }
}
