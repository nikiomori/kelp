import AppKit
import Core
import DesignKit
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinFiles

/// The Files tree's sizes and the card a file shows on hover: which rows get a size, and what each line of the card
/// says for each kind of file.

/// A file shows its size from 1 MB, a folder from 100 MB and only as the disk measure sized it; the project's own files
/// (`.files`, its root) never stand for a folder.
@Test(
    arguments: [
        ("big.bin", false, 2_000_000),
        ("exact.bin", false, 1_000_000),
        ("small.bin", false, nil),
        ("unknown.bin", false, nil),
        (".build", true, 8_900_000_000),
        ("dist", true, 150_000_000),
        ("cache", true, nil),   // measured, under 100 MB
        ("docs", true, nil),   // not measured
        ("", true, nil)   // the project's own files, measured as its root
    ] as [(String, Bool, Int?)])
@MainActor func aRowShowsTheSizeOfWhatIsBig(path: String, folder: Bool, bytes: Int?) {
    let files = ["big.bin": 2_000_000, "exact.bin": 1_000_000, "small.bin": 999_999]
    let items = [
        RepoDiskUsage.Item(path: "/p/.build", bytes: 8_900_000_000, what: .build, removable: true),
        RepoDiskUsage.Item(path: "/p/dist", bytes: 150_000_000, what: .ignored, removable: true),
        RepoDiskUsage.Item(path: "/p/cache", bytes: 99_000_000, what: .ignored, removable: true),
        RepoDiskUsage.Item(path: "/p/", bytes: 500_000_000, what: .files, removable: false)
    ]
    let shown = FileRowExtras.size(of: path, folder: folder, files: files, items: items, root: "/p")
    #expect(shown == bytes.map(DiskNames.size))
}

/// Before the disk is measured, no folder shows a size.
@Test @MainActor func aFolderShowsNoSizeBeforeTheMeasure() {
    #expect(FileRowExtras.size(of: ".build", folder: true, files: [:], items: nil, root: "/p") == nil)
}

/// A project opened through a link (/tmp is /private/tmp) still finds its folders in the measure, whose paths have
/// their links resolved.
@Test @MainActor func aFolderFindsItsSizeWhenTheProjectIsOpenedThroughALink() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sizes-\(UUID().uuidString)")
    let real = base.appendingPathComponent("real"), link = base.appendingPathComponent("link")
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    let measured = try #require(Paths.real(real.path)) + "/.build"
    let items = [RepoDiskUsage.Item(path: measured, bytes: 8_900_000_000, what: .build, removable: true)]
    let shown = FileRowExtras.size(of: ".build", folder: true, files: [:], items: items, root: link.path)
    #expect(shown == DiskNames.size(8_900_000_000))
}

private let now = Date(timeIntervalSince1970: 1_000_000)

/// Each kind of file as the card says it: its place line, its change line, and the other branches.
@Test(
    arguments: [
        (
            FileCard.Facts(
                path: "Resources/Localizable.xcstrings", bytes: 3_700_000, modified: now.addingTimeInterval(-120),
                letter: "M", lines: (48, 2), who: "edited by Claude Code in Files panel review",
                also: ["fix/files-panel-review"]),
            "Resources · 3.7 MB · modified 2m ago", "M +48 −2 · edited by Claude Code in Files panel review",
            ["Also changed on fix/files-panel-review"]
        ),
        (
            FileCard.Facts(
                path: "scripts/publish.sh", bytes: 2_200, modified: now.addingTimeInterval(-3600), letter: "M",
                lines: (6, 1)),
            "scripts · 2 KB · modified 1h ago", "M +6 −1", []
        ),
        (
            FileCard.Facts(
                path: "scripts/ui-smoke.sh", bytes: 4_400, modified: now.addingTimeInterval(-300), letter: "U",
                lines: (120, 0), who: "edited by Claude Code in Smoke scenes"),
            "scripts · 4 KB · modified 5m ago", "U +120 · edited by Claude Code in Smoke scenes", []
        ),
        (
            FileCard.Facts(
                path: "Resources/AppIcon.icns", bytes: 558_000, modified: now.addingTimeInterval(-180), letter: "M"),
            "Resources · 558 KB · modified 3m ago", "M", []
        ),
        (
            FileCard.Facts(path: "README.md", bytes: 19_000, modified: now.addingTimeInterval(-3 * 86_400)),
            "19 KB · modified 3d ago", nil, []
        ),
        (
            FileCard.Facts(path: "new.txt", bytes: 0, modified: now.addingTimeInterval(-10)),
            "Zero KB · modified now", nil, []
        )
    ] as [(FileCard.Facts, String, String?, [String])])
@MainActor func theCardSaysWhatAFileIs(facts: FileCard.Facts, place: String, change: String?, also: [String]) {
    #expect(FileCard.place(facts, now: now) == place)
    #expect(FileCard.change(facts)?.string == change)
    #expect(FileCard.also(facts) == also)
}

/// The card names the chat that edited the file last and counts the others; with no chat, nothing is guessed.
@Test(
    arguments: [
        ([], nil),
        ([("Claude Code", "Fix login", 10.0)], "edited by Claude Code in Fix login"),
        (
            [("Claude Code", "Smoke scenes", 10.0), ("Codex", "Release script", 20.0)],
            "edited by Codex in Release script and 1 more"
        ),
        (
            [("Codex", "A", 30.0), ("Claude Code", "B", 20.0), ("Claude Code", "C", 10.0)],
            "edited by Codex in A and 2 more"
        ),
        ([("Claude Code", nil, 10.0)], "edited by Claude Code"),   // a chat nobody named
        ([("Codex", "Release script", 10.0), ("Claude Code", nil, 20.0)], "edited by Claude Code and 1 more")
    ] as [([(String, String?, Double)], String?)])
@MainActor func theCardNamesTheLatestChat(edits: [(String, String?, Double)], said: String?) {
    let list = edits.map { FileCard.Edit(agent: $0.0, chat: $0.1, at: Date(timeIntervalSince1970: $0.2)) }
    #expect(FileCard.editedBy(list) == said)
}

/// A chat's last edit of a file: only edits count, not reads, and a path it wrote in another worktree under the project
/// counts only when that worktree is the folder shown.
@Test(
    arguments: [
        ("a.swift", nil, 20.0),   // the project's own place: worktree x's doesn't count here
        ("a.swift", "x", 30.0),
        ("a.swift", "y", 20.0),
        ("read.swift", nil, nil),   // only read
        ("gone.swift", nil, nil)
    ] as [(String, String?, Double?)])
@MainActor func aChatsLastEditOfAFile(path: String, worktree: String?, at: Double?) {
    func place(_ name: String, edits: Int, reads: Int = 0, last: Double, in tree: String? = nil) -> AgentWork.Place {
        var place = AgentWork.Place(kind: .file, name: name)
        place.edits = edits
        place.reads = reads
        place.last = Date(timeIntervalSince1970: last)
        place.worktree = tree
        return place
    }
    var work = AgentWork()
    work.places = [
        place("a.swift", edits: 2, last: 20), place("a.swift", edits: 1, last: 30, in: "x"),
        place("read.swift", edits: 0, reads: 3, last: 40), AgentWork.Place(kind: .folder, name: "gone.swift")
    ]
    #expect(FileCard.lastEdit(work, path: path, worktree: worktree) == at.map { Date(timeIntervalSince1970: $0) })
}

/// The name of a Claude Code worktree the panel shows, which an agent working from the project writes under.
@Test(
    arguments: [
        ("/p/.claude/worktrees/fix-login", "fix-login"), ("/p", nil), ("/p/.claude/worktrees/a/b", nil)
    ] as [(String, String?)])
@MainActor func theWorktreeANameStandsFor(path: String, name: String?) {
    #expect(FileCard.ownWorktree(path) == name)
}

/// The card keeps its inset on both sides of its widest line, so text never runs into the edge.
@Test @MainActor func theCardKeepsItsInsetOnBothSides() {
    var facts = FileCard.Facts(path: "README.md", also: [])
    facts.bytes = 7
    facts.modified = Date().addingTimeInterval(-360)
    let card = FileCardView(facts)
    card.setFrameSize(card.fittingSize)
    card.layoutSubtreeIfNeeded()
    for line in card.arrangedSubviews {
        let text = line.alignmentRect(forFrame: line.frame)
        #expect(text.minX >= Metrics.popoverInset - 0.5)
        #expect(text.maxX <= card.bounds.width - Metrics.popoverInset + 0.5)
        #expect(text.width >= line.intrinsicContentSize.width - 0.5)   // whole, not cut to make room
    }
}
