import AppKit
import Core
import DesignKit
import Foundation
import GitKit
import TestSupport
import Testing

@testable import BuiltinGit
@testable import KelpKit

/// A PNG of one colour, as a file has it.
@MainActor private func png(_ color: NSColor, _ width: Int = 40, _ height: Int = 30) throws -> Data {
    let rep = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return try #require(rep.representation(using: .png, properties: [:]))
}
private func diff(_ path: String, _ header: String, binary: Bool = true) -> FileDiff {
    FileDiff(path: path, header: "diff --git a/\(path) b/\(path)\n" + header, hunks: [], binary: binary)
}
private let modified = "index 1111111..2222222 100644\nBinary files differ"

private struct SidesCase: Sendable {
    let path: String, header: String, live: Bool, sides: [PictureSides.Side]?
}
private let sidesCases: [SidesCase] = [
    .init(path: "a.png", header: modified, live: false, sides: [.blob("1111111"), .blob("2222222")]),
    .init(path: "a.PNG", header: modified, live: true, sides: [.blob("1111111"), .file]),
    .init(
        path: "a.png", header: "new file mode 100644\nindex 0000000..2222222\n", live: false,
        sides: [.none, .blob("2222222")]),
    .init(path: "a.png", header: "new file mode 100644\n--- /dev/null", live: true, sides: [.none, .file]),
    .init(
        path: "a.png", header: "deleted file mode 100644\nindex 1111111..0000000\n", live: true,
        sides: [.blob("1111111"), .none]),
    .init(path: "a.png", header: "similarity index 100%\nrename from b.png\nrename to a.png", live: false, sides: nil),
    .init(path: "a.png", header: "index 1111111..2222222 120000", live: false, sides: nil),   // a link
    .init(path: "a.png", header: "new file mode 120000\nindex 0000000..2222222", live: false, sides: nil),
    .init(path: "a.svg", header: modified, live: false, sides: [.blob("1111111"), .blob("2222222")]),
    .init(path: "a.zip", header: modified, live: false, sides: nil),
    .init(path: "a", header: modified, live: false, sides: nil)
]
@Test(arguments: sidesCases)
private func aDiffSaysWhichPicturesItIsBetween(_ c: SidesCase) {
    let sides = PictureSides(diff(c.path, c.header), live: c.live)
    #expect(sides.map { [$0.old, $0.new] } == c.sides)
}

@Test func anImageGetsAPictureRowAndAnotherBinaryFileItsLine() {
    let text = Hunk(
        header: "@@ -1 +1 @@", oldStart: 1, newStart: 1,
        lines: [DiffLine(kind: .add, text: "<svg/>", oldLine: nil, newLine: 1)])
    var svg = diff("b.svg", modified, binary: false)
    svg.hunks = [text]
    let rows = DiffRows.build([diff("a.png", modified), svg, diff("c.zip", modified)], sideBySide: false)
    #expect(
        rows == [
            .file(path: "a.png", additions: 0, deletions: 0), .picture(file: 0),
            .file(path: "b.svg", additions: 1, deletions: 0), .picture(file: 1),   // over the lines
            .hunk(file: 1, index: 0, header: "@@ -1 +1 @@"), .line(file: 1, text.lines[0]),
            .file(path: "c.zip", additions: 0, deletions: 0), .binary(path: "c.zip")
        ])
}

@Test func aCommentOnAPictureStandsUnderIt() {
    func comment(_ line: Int, _ state: DiffComment.State = .open) -> DiffComment {
        DiffComment(
            worktreeId: "w", file: "a.png", startLine: line, endLine: line, quote: "", text: "t", state: state)
    }
    let whole = comment(0)
    let rows = DiffRows.reviewRows(
        [diff("a.png", modified)], comments: [whole, comment(0, .resolved), comment(3)], sideBySide: true,
        hideFileRows: true)
    #expect(rows == [.diff(.picture(file: 0)), .comment(whole)])
}

/// A redrawn image marked Viewed comes back unread: it has no lines to tell the versions apart by.
@Test func aRedrawnImageIsUnreadAgain() {
    let first = diff("a.png", modified), next = diff("a.png", "index 1111111..3333333 100644\nBinary files differ")
    let marks = ViewedFiles.read(ViewedFiles.marking(first, true, in: [:], diffs: [first]))
    #expect(ViewedFiles.viewed(first, in: marks) && !ViewedFiles.viewed(next, in: marks))
}

@MainActor private func shown(_ width: Int, _ height: Int) throws -> PictureSide {
    .picture(try #require(DiffPicture(try png(.red, width, height))))
}

@MainActor @Test func picturesStandSideBySideOrOneOverTheOther() throws {
    let small = try shown(100, 50), wide = try shown(1000, 500)
    func plan(_ old: PictureSide, _ new: PictureSide, _ sideBySide: Bool, _ width: CGFloat = 800) -> PicturePlan {
        PicturePlan(old: old, new: new, sideBySide: sideBySide, width: width)
    }
    let two = plan(small, small, true)
    #expect(!two.overlaid && two.old?.midX == 200 && two.new?.midX == 600)
    #expect(two.old?.size == CGSize(width: 100, height: 50))   // its own size, not the column's
    let one = plan(small, small, false)
    #expect(one.overlaid && one.old == one.new && one.new?.midX == 400 && one.namesBeside)
    let big = plan(wide, wide, false)
    #expect(big.overlaid && big.new?.size == CGSize(width: 760, height: 380) && !big.namesBeside)
    let resized = plan(small, wide, false)   // a new size: side by side in either layout
    #expect(!resized.overlaid && resized.old?.midX == 200 && resized.new?.width == 360)
    #expect(resized.height > 180 + PicturePlan.top)   // as tall as the taller
    for alone in [plan(.none, small, true), plan(.none, small, false)] {
        #expect(alone.old == nil && alone.new?.midX == 400 && !alone.overlaid)
    }
    #expect(plan(small, .none, true).new == nil)
    #expect(!plan(.missing("no"), small, false).overlaid)
}

@MainActor @Test func aPictureIsReadWithItsSize() throws {
    let read = try #require(DiffPicture(try png(.red, 40, 30)))
    #expect(read.size == CGSize(width: 40, height: 30) && read.facts.hasPrefix("40 × 30 · "))
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="12"><rect width="9" height="9"/></svg>"#
    #expect(DiffPicture(Data(svg.utf8))?.size == CGSize(width: 24, height: 12))
    #expect(DiffPicture(Data("not a picture".utf8)) == nil)
}

/// Pictures past the memory they may take are let go, the one read longest ago first, and keep their size.
@MainActor @Test func oldPicturesAreLetGo() throws {
    var pictures = DiffPictures()
    let big = try #require(DiffPicture(try png(.red, 3200, 3200)))   // 41 MB
    let count = DiffPictures.room / big.cost + 1
    for n in 0..<count { pictures.keep(.init(key: "k", shown: .picture(big)), in: .init(path: "\(n)", old: false)) }
    let first = pictures.read[.init(path: "0", old: false)]?.shown.picture
    #expect(first?.image == nil && first?.size == big.size)
    #expect(pictures.read[.init(path: "\(count - 1)", old: false)]?.shown.picture?.image != nil)
}

extension AppOfItsOwn {
    /// The whole way, against a real daemon and repository: a changed image shows both versions, the layout switch
    /// lays one over the other, → moves the divider, a new version on disk replaces the new side, and a comment is on
    /// the picture as a whole.
    @Test func aChangedImageIsShownInTheDiff() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let file = URL(fileURLWithPath: rig.repo + "/logo.png")
        try png(.red).write(to: file)
        try rig.git("add", ".")
        try rig.git("commit", "-qm", "logo")
        try png(.blue).write(to: file)
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 1600, 700)
        vc.view.window?.setContentSize(NSSize(width: 1600, height: 700))   // room for two columns
        vc.view.layoutSubtreeIfNeeded()
        vc.layoutToggle.selectedSegment = 0
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        #expect(vc.sideBySide)
        let row = try #require(vc.rows.indices.first { vc.picturePath($0) == "logo.png" })
        func view() -> DiffPictureView? {
            vc.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? DiffPictureView
        }
        func read(_ old: Bool) -> DiffPicture? {
            vc.pictures.read[.init(path: "logo.png", old: old)]?.shown.picture
        }
        _ = view()
        #expect(try await waitFor { read(true) != nil && read(false) != nil })
        let size = CGSize(width: 40, height: 30)
        #expect(read(true)?.size == size && read(false)?.size == size)
        #expect(!vc.nudgePicture(1))   // nothing selected
        vc.table.selectRowIndexes([row], byExtendingSelection: false)
        #expect(!vc.nudgePicture(1))   // side by side has no divider

        view()?.content.sideBySide = false
        #expect(vc.nudgePicture(1))
        #expect(vc.pictures.split["logo.png"] == 0.5 + DiffPictureView.step)

        try png(.green, 60, 30).write(to: file)   // git's status is the same: modified
        #expect(try await waitFor { read(false)?.size.width == 60 })
        #expect(read(true)?.size == size)

        vc.table.selectRowIndexes([row], byExtendingSelection: false)
        vc.addComment()   // the toolbar's Comment
        #expect(
            vc.rows.dropFirst(row + 1).first == .draft && vc.notes.draft?.file == "logo.png" && vc.notes.draft?.end == 0
        )
        try #require(vc.table.numberOfRows == vc.rows.count)
        let card = vc.table.view(atColumn: 0, row: row + 1, makeIfNecessary: true)
        #expect(card != nil && card === vc.notes.draft?.card)   // the table shows it, not only the rows
        vc.notes.draft?.field.stringValue = "Too dark"
        vc.saveDraft()
        #expect(try await waitFor { vc.notes.saved.first?.text == "Too dark" })
        #expect(vc.notes.saved.first?.endLine == 0)
        #expect(vc.rows.dropFirst(row + 1).first == .comment(try #require(vc.notes.saved.first)))
    }
}

extension AppOfItsOwn {
    /// The card to write a comment in stands under the line it's on, in the table and not only in its rows.
    @Test func aLinesCommentCardIsShown() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let file = URL(fileURLWithPath: rig.repo + "/cart.txt")
        try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8)
        try rig.git("add", ".")
        try rig.git("commit", "-qm", "cart")
        try "one\n2\n".write(to: file, atomically: true, encoding: .utf8)
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 1000, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        let row = try #require(vc.rows.indices.last { vc.shownLine($0)?.1.newLine == 2 })
        vc.openDraft(at: row)
        try #require(vc.table.numberOfRows == vc.rows.count)
        let card = vc.table.view(atColumn: 0, row: row + 1, makeIfNecessary: true)
        #expect(card != nil && card === vc.notes.draft?.card)
        let editor = try #require(vc.notes.draft?.field.currentEditor())
        #expect(vc.view.window?.firstResponder === editor)   // ready to type in
    }
}
