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
