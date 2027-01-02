import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// A remote project's disk is its host's, and what's chosen there goes aside on it: the Disk Usage tab doesn't say
/// "this Mac" or "Trash" of it.
@Test func aRemoteProjectsDiskWordsNameItsHost() {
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

/// The foot's words after the size of a remote project, which Clean doesn't reach: what rebuilds, else the host. On this
/// Mac the size gets no words: Clean says how much can go.
@Test(
    arguments: [
        ([RepoDiskUsage.What.files, .build], nil, nil),
        ([.files, .build], "box", "\(DiskNames.size(3 << 20)) rebuilds"),
        ([.files], "box", "on box"),
        ([.files], nil, nil)
    ] as [([RepoDiskUsage.What], String?, String?)])
func theFootSaysWhatRebuildsOnAHostElseTheHost(parts: [RepoDiskUsage.What], host: String?, says: String?) {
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

/// The footer's tooltip says what happens to what Clean takes, and its word afterwards says "freed" only of what no
/// longer takes space: a scratch folder is in the Trash.
@Test(
    arguments: [
        ([part(.build, "/b")], "Delete 1 build that can be made again.", "Freed \(DiskNames.size(1 << 20))"),
        (
            [part(.build, "/b"), part(.build, "/c")], "Delete 2 builds that can be made again.",
            "Freed \(DiskNames.size(2 << 20))"
        ),
        (
            [part(.build, "/b"), part(.scratch, "/s")],
            "Delete 1 build that can be made again. Move 1 chat’s temporary files to the Trash.",
            "Cleaned \(DiskNames.size(2 << 20))"
        ),
        (
            [part(.scratch, "/s"), part(.scratch, "/t")], "Move 2 chats’ temporary files to the Trash.",
            "Cleaned \(DiskNames.size(2 << 20))"
        )
    ] as [([RepoDiskUsage.Item], String, String)])
func theFootSaysWhatCleanDoes(items: [RepoDiskUsage.Item], before: String, after: String) {
    #expect(DiskNames.cleaning(items) == before && DiskNames.freed(items) == after)
}

/// The stripes empty as far as the clean is, also inside one big build, and never past it when its files took more than
/// was measured. The total keeps a part until all of it is gone. Another path's news isn't this clean's.
@Test(
    arguments: [
        ([], 0, 10), ([("/a", 1, false)], 0.25, 10), ([("/a", 9, false)], 0.5, 10), ([("/a", 2, true)], 0.5, 8),
        ([("/a", 2, true), ("/b", 1, false)], 0.75, 8), ([("/a", 2, true), ("/a", 1, false)], 0.5, 8),
        ([("/a", 2, true), ("/b", 0, true)], 1, 6), ([("/files", 3, true)], 0, 10)
    ] as [([(String, Int, Bool)], Double, Int)])
func theStripesEmptyAsFarAsTheCleanIs(heard: [(String, Int, Bool)], emptied: Double, left: Int) {
    let cleaning = cleaned(heard)
    #expect(cleaning.emptied == emptied && cleaning.left(at: emptied) == left << 20)
}

/// A clean that went at once is still drawn part by part: the total drops as the pen passes each.
@Test(arguments: [(0, 10), (0.4, 10), (0.5, 8), (0.9, 8), (1, 6)])
func theTotalDropsAsThePenPasses(drawn: Double, left: Int) {
    let cleaning = cleaned([("/a", 2, true), ("/b", 2, true)])
    #expect(cleaning.left(at: drawn) == left << 20 && cleaning.unseen > 0)
}

private func cleaned(_ heard: [(String, Int, Bool)]) -> DiskCleaning {
    let items = [part(.build, "/a", mb: 2), part(.build, "/b", mb: 2), part(.files, "/files", mb: 6)]
    var cleaning = DiskCleaning(items, taking: ["/a", "/b"])
    for (path, mb, gone) in heard { cleaning.heard(DiskCleanEvent(id: "r", path: path, freed: mb << 20, gone: gone)) }
    return cleaning
}

private func at(_ day: Int, _ hour: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)) ?? .distantPast
}

/// The night belongs to the morning after it.
@Test(
    arguments: [
        (at(9, 23), at(10, 9), "last night"), (at(10, 3), at(10, 9), "last night"), (at(10, 3), at(10, 4), "today"),
        (at(10, 8), at(10, 9), "today"), (at(9, 12), at(10, 9), "yesterday"), (at(9, 23), at(11, 9), "2 days ago"),
        (at(9, 23), at(9, 23), "today")
    ])
func aCleanSaysItsDay(then: Date, now: Date, says: String) { #expect(DiskNames.day(then, now: now) == says) }

/// The tab's line: when to expect a clean, what the last one took and what stayed, or why the last try failed.
@Test(
    arguments: [
        (AutoClean(), "Kelp checks once a day."),
        (AutoClean(cleaned: took(3, 2)), "Cleaned \(DiskNames.size(5 << 20)) last night: 3 builds, 2 chats’ scratch"),
        (AutoClean(cleaned: took(1, 0)), "Cleaned \(DiskNames.size(5 << 20)) last night: 1 build"),
        (
            AutoClean(cleaned: took(2, 1, inUse: 1)),
            "Cleaned \(DiskNames.size(5 << 20)) last night: 2 builds, 1 chat’s scratch. 1 build in use stayed."
        ),
        (
            AutoClean(cleaned: took(2, 0, kept: 1)),
            "Cleaned \(DiskNames.size(5 << 20)) last night: 2 builds. Kept 1: it changed this week."
        ),
        (
            AutoClean(cleaned: took(2, 0), failed: .init(at: at(10, 3), why: "The open files weren't listed.")),
            "Couldn’t clean last night: the open files weren't listed."
        )
    ])
func theTabSaysWhatCleaningByItselfDid(last: AutoClean, says: String) {
    #expect(DiskNames.byItself(last, now: at(10, 9)) == says)
}

private func took(_ builds: Int, _ scratch: Int, inUse: Int = 0, kept: Int = 0) -> AutoClean.Cleaned {
    .init(
        at: at(10, 3), bytes: 5 << 20, builds: builds, scratch: scratch, inUse: inUse, kept: kept,
        why: kept > 0 ? "It changed this week." : nil)
}

extension AppOfItsOwn {
    /// The footer tells of a clean Kelp did by itself for a day, or until the user saw it in the tab. A project shown
    /// before is measured again.
    @Test func aCleanByItselfIsNewsUntilSeen() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let sizes = DiskSizes(), id = rig.project.id
        sizes.measure(id, app: rig.app)
        try await waitFor { sizes.byItself[id] != nil }
        let before = try #require(sizes.byRepo[id]?.at)
        #expect(AutoCleanNews.of(id, sizes, app: rig.app) == nil)
        let clean = AutoClean.Cleaned(at: Date(), bytes: 5 << 20, builds: 1, scratch: 0)
        sizes.heard(AutoCleanEvent(id: id, clean: AutoClean(cleaned: clean)), app: rig.app)
        #expect(AutoCleanNews.of(id, sizes, app: rig.app) == clean)
        #expect(AutoCleanNews.of(id, sizes, app: rig.app, now: clean.at.addingTimeInterval(86401)) == nil)
        AutoCleanNews.saw(clean.at, of: id, app: rig.app)
        #expect(AutoCleanNews.of(id, sizes, app: rig.app) == nil)
        try await waitFor { sizes.byRepo[id].map { $0.at > before } ?? false }
    }

    /// The footer's Clean deletes the build, and the footer follows: it cleans, says what it freed, and counts the
    /// build no longer, without another measure.
    @Test func theFootCleansWhatIsTrash() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let fm = FileManager.default, build = rig.repo + "/.build"
        try ".build/\n".write(toFile: rig.repo + "/.git/info/exclude", atomically: true, encoding: .utf8)
        try fm.createDirectory(atPath: build, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 2 << 20).write(to: URL(fileURLWithPath: build + "/app"))
        for path in [build + "/app", build] {
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: path)
        }
        let sizes = DiskSizes(), id = rig.project.id
        sizes.measure(id, app: rig.app)
        try await waitFor { sizes.byRepo[id] != nil }
        let trash = try #require(sizes.byRepo[id]).items.toClean, at = sizes.byRepo[id]?.at
        #expect(trash.count == 1)
        sizes.cleanAll(id, app: rig.app)
        try await waitFor { sizes.cleaning[id] != nil }
        #expect(await sizes.clean(trash.map(\.path), of: id, app: rig.app) == nil)   // one at a time
        try await waitFor { sizes.freed[id] != nil }
        #expect(sizes.freed[id]?.words == "Freed \(DiskNames.size(trash.bytes))" && !fm.fileExists(atPath: build))
        #expect(sizes.cleaning[id] == nil && sizes.byRepo[id]?.at == at)
        #expect(sizes.byRepo[id]?.items.contains { $0.what == .build } == false)
    }
}
