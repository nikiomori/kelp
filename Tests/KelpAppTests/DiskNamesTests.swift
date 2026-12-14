import Core
import Foundation
import Testing

@testable import BuiltinFiles

/// A remote project's disk is its host's, and what's chosen there goes aside on it: the Disk Usage tab doesn't say
/// "this Mac" or "Trash" of it.
@Test func aRemoteProjectsDiskWordsNameItsHost() {
    let build = RepoDiskUsage.Item(path: "/p/.build", bytes: 3 << 20, what: .build, removable: true)
    let files = RepoDiskUsage.Item(path: "/p", bytes: 1 << 20, what: .files, removable: false)
    #expect(DiskNames.place(host: nil) == "on this Mac" && DiskNames.place(host: "box") == "on box")
    #expect(DiskNames.move(count: 1, host: nil) == "Move 1 Item to Trash")
    #expect(DiskNames.move(count: 3, host: nil) == "Move 3 Items to Trash")
    #expect(DiskNames.move(count: 1, host: "box") == "Move 1 Item Aside")
    #expect(DiskNames.move(count: 3, host: "box") == "Move 3 Items Aside")
    #expect(DiskNames.move(count: 0, host: nil) == "Move to Trash")   // nothing chosen: no "0 Items"
    #expect(DiskNames.move(count: 0, host: "box") == "Move Aside")
    #expect(DiskNames.aside(on: "box") == "Into the project’s .git/kelp-trash on box, which keeps them a week.")
}

/// The tab's sentence names only what there is: no "Zero KB needs a look first" beside what rebuilds.
@Test(arguments: [
    (3 << 20, 1 << 20, "\(DiskNames.size(3 << 20)) can be rebuilt, \(DiskNames.size(1 << 20)) needs a look first."),
    (3 << 20, 0, "\(DiskNames.size(3 << 20)) can be rebuilt."),
    (0, 1 << 20, "Nothing that rebuilds by itself. \(DiskNames.size(1 << 20)) needs a look first."),
    (0, 0, "Nothing that rebuilds by itself.")
])
func theDiskSummaryNamesOnlyWhatThereIs(rebuilds: Int, check: Int, says: String) {
    #expect(DiskNames.summary(rebuilds: rebuilds, check: check) == says)
}

/// The foot's bar sets the groups side by side, so it shows only when there are two or more: one group alone is a bar
/// with nothing to compare.
@MainActor
@Test(arguments: [
    ([RepoDiskUsage.What.files], false),
    ([.build], false),
    ([.files, .chats], false),   // two parts, both left alone: one group
    ([.files, .build], true),
    ([.files, .build, .chats], true)
])
func theFootsBarShowsOnlyWithTwoGroups(parts: [RepoDiskUsage.What], shows: Bool) {
    let items = parts.enumerated().map { i, what in
        RepoDiskUsage.Item(path: "/p/\(i)", bytes: 1 << 20, what: what, removable: true)
    }
    #expect(DiskBar.shows(items) == shows)
}

/// The foot's words after the size: what rebuilds, else the host of a remote project. A project on this Mac with
/// nothing to rebuild gets no words: "on this Mac" says nothing there.
@Test(
    arguments: [
        ([RepoDiskUsage.What.files, .build], nil, "\(DiskNames.size(3 << 20)) rebuilds"),
        ([.files, .build], "box", "\(DiskNames.size(3 << 20)) rebuilds"),
        ([.files], "box", "on box"),
        ([.files], nil, nil),
        ([.files, .chats], nil, nil)
    ] as [([RepoDiskUsage.What], String?, String?)])
func theFootSaysWhatRebuildsElseTheHost(parts: [RepoDiskUsage.What], host: String?, says: String?) {
    let items = parts.enumerated().map { i, what in
        RepoDiskUsage.Item(path: "/p/\(i)", bytes: what == .build ? 3 << 20 : 1 << 20, what: what, removable: true)
    }
    #expect(DiskNames.foot(items, host: host) == says)
}

/// The foot's bar runs the footer's whole width: its parts and the gaps between them fill it, in the tab's order, each
/// as wide as its share, and a sliver stays visible.
@MainActor
@Test(
    arguments: [
        ([(RepoDiskUsage.What.build, 64), (.ignored, 18), (.files, 18)], 176.0),
        ([(.ignored, 31), (.files, 69)], 296.0),
        ([(.build, 1), (.files, 9_999)], 176.0)
    ] as [([(RepoDiskUsage.What, Int)], CGFloat)])
func theFootsBarFillsItsWidth(parts: [(RepoDiskUsage.What, Int)], width: CGFloat) {
    let items = parts.enumerated().map { i, part in
        RepoDiskUsage.Item(path: "/p/\(i)", bytes: part.1 << 20, what: part.0, removable: true)
    }
    let drawn = DiskBar.parts(items, width: width)
    #expect(drawn.map(\.group) == DiskGroup.allCases.filter { items.of($0).bytes > 0 })
    #expect(drawn.allSatisfy { $0.width >= DiskBar.gap })
    let filled = drawn.map(\.width).reduce(0, +) + DiskBar.gap * CGFloat(drawn.count - 1)
    if drawn.allSatisfy({ $0.width > DiskBar.gap }) { #expect(abs(filled - width) < 0.001) }
    #expect(filled >= width - 0.001)
}

private func part(
    _ what: RepoDiskUsage.What, _ path: String, days: Double = 30, inUse: Bool = false, owner: String? = nil,
    orphan: Bool? = nil, removable: Bool = true, mb: Int = 1
) -> RepoDiskUsage.Item {
    var item = RepoDiskUsage.Item(path: path, bytes: mb << 20, what: what, removable: removable)
    (item.changed, item.inUse) = (Date(timeIntervalSinceNow: -days * 86400), inUse)
    (item.owner, item.orphan) = (owner, orphan)
    return item
}

/// A part outside the project says where it is and whose: a build its whole path and the worktree it was made for, a
/// scratch folder its chat rather than the number Claude Code gave it.
@Test(
    arguments: [
        (
            part(.build, "/private/tmp/kb/D", owner: "/p/.claude/worktrees/card", orphan: true), "/tmp/kb/D",
            "A build for card, a worktree that’s gone"
        ),
        (part(.build, "/private/tmp/kb/D", owner: "/p", orphan: false), "/tmp/kb/D", "A build for p"),
        (part(.build, "/private/tmp/kb/D", inUse: true, owner: "/p"), "/tmp/kb/D", "A build in use"),
        (part(.build, "/p/.build"), ".build", "The next build makes it again"),
        (part(.scratch, "/private/tmp/c/s/1", owner: "Fix it"), "Scratch: Fix it", nil),
        (part(.scratch, "/private/tmp/c/s/1", removable: false), "Scratch: 1", "A worktree is inside it")
    ] as [(RepoDiskUsage.Item, String, String?)])
func partsOutsideTheProjectSayWhoseTheyAre(item: RepoDiskUsage.Item, name: String, detail: String?) {
    #expect(DiskNames.name(item, root: "/p") == name)
    if let detail { #expect(DiskNames.detail(item) == detail) }
}

/// A chat's scratch folder is the user's to judge for a week and trash after it. A build in use stays in its group and
/// isn't cleaned.
@MainActor
@Test(
    arguments: [
        (part(.scratch, "/s", days: 6), DiskGroup.check, false), (part(.scratch, "/s", days: 8), .rebuilds, true),
        (part(.scratch, "/s", days: 8, inUse: true), .rebuilds, false),
        (part(.scratch, "/s", days: 8, removable: false), .check, false),
        (part(.build, "/b", days: 0, inUse: true), .rebuilds, false), (part(.build, "/b"), .rebuilds, true),
        (part(.ignored, "/i"), .check, false), (part(.worktree, "/w"), .check, false),
        (part(.chats, "/c"), .leftAlone, false)
    ] as [(RepoDiskUsage.Item, DiskGroup, Bool)])
func onlyTrashIsCleaned(item: RepoDiskUsage.Item, group: DiskGroup, cleans: Bool) {
    #expect(DiskGroup(item) == group && item.cleans() == cleans && [item].toClean.isEmpty == !cleans)
    #expect(DiskList.cleans([item], host: nil) == cleans)
    #expect(!DiskList.cleans([item, part(.ignored, "/dist")], host: nil))   // one to judge: all go to the Trash
    #expect(!DiskList.cleans([item], host: "box") && !DiskList.cleans([], host: nil))
}

/// What a clean says: the space the builds freed, what only went to the Trash, and the builds that stayed.
@Test func aCleanSaysWhatItFreed() {
    let size = DiskNames.size(3 << 20), build = part(.build, "/b", mb: 3), scratch = part(.scratch, "/s", mb: 3)
    #expect(DiskNames.cleaned([build], inUse: 0) == "Freed \(size).")
    #expect(DiskNames.cleaned([build], inUse: 1) == "Freed \(size). 1 build in use stayed.")
    #expect(DiskNames.cleaned([build], inUse: 4) == "Freed \(size). 4 builds in use stayed.")
    #expect(DiskNames.cleaned([build, scratch], inUse: 0).hasPrefix("Freed \(size). Moved Scratch: s to the Trash"))
    #expect(DiskNames.clean(count: 1) == "Clean 1 Item" && DiskNames.clean(count: 12) == "Clean 12 Items")
}
