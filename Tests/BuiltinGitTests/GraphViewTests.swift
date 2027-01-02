import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinGit
@testable import DesignKit
@_spi(Window) @testable import KelpKit

private func row(
    _ hash: String = "h", lane: Int = 0, top: [[Int]] = [], bottom: [[Int]] = [], line: Int? = 0,
    bottomLines: [Int]? = nil, cutOut: [GraphCut]? = nil, cutIn: Int? = nil
) -> GraphCommit {
    GraphCommit(
        hash: hash, parents: [], author: "", date: 0, subject: "about \(hash)", refs: [], lane: lane, top: top,
        bottom: bottom, line: line, bottomLines: bottomLines, cutOut: cutOut, cutIn: cutIn)
}

/// A row's graph is as wide as what it draws, a far line's end beside the dot included, and never wider than the
/// lanes that fit: past them the lines share the last lane, so nothing is drawn over the row's words.
@MainActor
@Test(
    arguments: [
        (row(), 1), (row(top: [[0, 0], [2, 2]], bottom: [[0, 0], [2, 2]]), 3),
        (row(lane: 1, cutOut: [GraphCut(first: false, line: 0)]), 3),   // a merged far line leaves to the side
        (row(lane: 1, cutOut: [GraphCut(first: true, line: 1)]), 2),   // one that runs out goes straight down
        (row(top: [[0, 0]], cutIn: 2), 2),   // a far line comes in beside the line already there
        (row(cutIn: 2), 1),   // and straight down where there is none
        (row(lane: 1, bottom: [[1, 1], [2, 2]], cutOut: [GraphCut(first: false, line: 0)]), 4),   // past a lane taken
        (row(top: [[0, 0], [1, 1]], cutIn: 2), 3),
        (row(lane: 8, top: [[3, 3], [8, 8]]), Int.max)   // more lines than fit
    ])
func aRowsGraphIsAsWideAsItDraws(commit: GraphCommit, lanes: Int) {
    #expect(SourceControlController.graphWidth(commit) == GraphView.width(lanes: min(lanes, GraphView.maxLanes)))
    let drawn = ([commit.lane] + commit.top.flatMap { $0 }).map { GraphView.x($0) }.max() ?? 0
    #expect(drawn < SourceControlController.graphWidth(commit))
}

/// A line's colour is its own, not its lane's: the branch checked out has the first to itself, the other lines take
/// the rest in turn, and a graph from a daemon that names no lines is coloured by lane as before.
@MainActor
@Test(
    arguments: [(0, 3, 0), (1, 0, 1), (7, 0, 7), (8, 0, 1), (15, 2, 1), (nil, 3, 3), (nil, 9, 1)] as [(Int?, Int, Int)])
func aLineHasItsOwnColour(line: Int?, lane: Int, ink: Int) {
    #expect(GraphView.ink(line, lane: lane) == ink)
    #expect(row(lane: lane, line: line).ink == ink)
}

/// Under an opened commit, its files' rows carry on the lines that run below it, each in its colour, once each.
@MainActor @Test func aCommitsFilesCarryItsLinesOn() {
    let commit = row(bottom: [[2, 2], [0, 0], [0, 2]], bottomLines: [3, 0, 3])
    #expect(commit.below == [GraphLine(lane: 0, ink: 0), GraphLine(lane: 2, ink: 3)])
    #expect(row(lane: 1, bottom: [[1, 1]], line: nil).below == [GraphLine(lane: 1, ink: 1)])
}

/// Whether each point down `lane` (the commit's own unless given) is painted, from under the dot to the row's foot, in
/// a row `height` tall whose ends' words are at `words`. A line's width is looked at, not one column of pixels: at one
/// pixel a point a line falls between two.
@MainActor private func painted(
    _ commit: GraphCommit, lane: Int? = nil, height: CGFloat = CommitCell.lineHeight, words: [Int: CGFloat] = [:]
) throws -> [Bool] {
    let view = GraphView()
    view.frame = NSRect(x: 0, y: 0, width: GraphView.width(lanes: commit.lanesDrawn), height: height)
    view.commit = commit
    view.wordsAt = words
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let scale = CGFloat(rep.pixelsHigh) / view.bounds.height, x = GraphView.x(lane ?? commit.lane)
    let across = Int((x - 1) * scale)...Int((x + 1) * scale)
    return (Int((CommitCell.lineHeight / 2 + 5) * scale)..<rep.pixelsHigh).map { y in
        across.contains { $0 < rep.pixelsWide && (rep.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.3 }
    }
}

/// A line too long to draw whole ends in an arrow, a line with no gap: in a row with words for it, down to beside the
/// words; in one without, to the row's foot. The row under the arrow's tip is clear, where a line that goes on is drawn
/// to the very foot.
@MainActor @Test func aLineThatRunsOutEndsInAnArrowBesideItsWords() throws {
    let cut = row(cutOut: [GraphCut(first: true, line: 0)])
    let two = CommitCell.height([], remotes: [], ends: 2)
    let beside = try painted(cut, height: two, words: [0: CommitCell.wordsAt(0, refs: [], remotes: [])])
    let end = try #require(beside.firstIndex(of: false))
    #expect(!beside[end...].contains(true))   // one stretch, no dots
    let scale = Double(beside.count) / Double(two - CommitCell.lineHeight / 2 - 5)
    let words = Double(CommitCell.wordsAt(0, refs: [], remotes: []) - CommitCell.lineHeight / 2 - 5)
    #expect((1...6).contains(Double(end) / scale - words))   // the tip is just past their middle
    #expect(try !painted(row(bottom: [[0, 0]], bottomLines: [0]), height: two).contains(false))
}

/// A line that joins or leaves a commit from the side ends in the first lane with no line in that half of the row, so
/// it never lies on another line; a line in the row's other half doesn't push it.
@MainActor
@Test(
    arguments: [
        (row(lane: 1), true, 2), (row(lane: 1, bottom: [[1, 1], [2, 2]]), true, 3),
        (row(lane: 1, bottom: [[1, 1], [2, 2], [3, 3]]), true, 4),
        (row(lane: 1, top: [[2, 2]], bottom: [[1, 1]]), true, 2),
        (row(lane: 1, top: [[2, 2]], bottom: [[1, 1]]), false, 3),
        (row(top: [[1, 0]]), false, 2)   // a line turning into the dot from the next lane takes it too
    ])
func aSideEndRunsToTheFirstFreeLane(commit: GraphCommit, below: Bool, lane: Int) {
    #expect(commit.sideLane(below: below) == lane)
}

/// Drawn, such an end stands in its free lane and leaves the line in the lane between alone: that line is whole,
/// and the end is in the lane after it.
@MainActor @Test func aSideEndIsDrawnInTheOpen() throws {
    let merge = row(bottom: [[0, 0], [1, 1]], bottomLines: [0, 2], cutOut: [GraphCut(first: false, line: 3)])
    #expect(try !painted(merge, lane: 1).contains(false))   // the line beside the dot, whole
    #expect(try painted(merge, lane: 2).contains(true))   // the end, past it
    #expect(try !painted(row(bottom: [[0, 0], [1, 1]]), lane: 2).contains(true))   // nothing there without one
}

/// The ends of a commit's cut lines, in the order its row keeps them: the one come back from above, from the side
/// where a line arrives straight, then those going down, straight for the first parent's
/// and from the side for another's.
@MainActor
@Test(
    arguments: [
        (row(), []),
        (
            row(cutOut: [GraphCut(first: true, line: 1, to: "p"), GraphCut(first: false, line: 0, to: "q")]),
            [CutEnd(down: true, side: false, line: 1, to: "p"), CutEnd(down: true, side: true, line: 0, to: "q")]
        ),
        (row(cutIn: 2), [CutEnd(down: false, side: false, line: 2)]),
        (
            row(top: [[0, 0]], cutOut: [GraphCut(first: true, line: 0, to: "p")], cutIn: 2),
            [CutEnd(down: false, side: true, line: 2), CutEnd(down: true, side: false, line: 0, to: "p")]
        )
    ])
func aCommitsCutLinesHaveTheirEnds(commit: GraphCommit, ends: [CutEnd]) {
    #expect(commit.ends == ends)
}

/// Six commits: the lines of `a`, `b` and `d` are cut on their way to `p`, `a`'s on the same line, and `c`'s leads to a
/// commit not loaded.
private let cuts = [
    row("a", cutOut: [GraphCut(first: true, line: 1, to: "p")]),
    row("b", cutOut: [GraphCut(first: false, line: 1, to: "p")]),
    row("c", cutOut: [GraphCut(first: true, line: 3, to: "gone")]),
    row("d", cutOut: [GraphCut(first: true, line: 4, to: "p")]), row("x"), row("p", line: 1, cutIn: 1)
]

/// The end of a cut line says what the line is to the commit and names the commit it leads to: where its branch
/// started, where the same line goes on, what a merge brought in, or which commit it leads up to, with how many more.
/// Coming from one of those, the row names that one first. Its tooltip says how far, or lists them all. With the other
/// end not loaded it says so, and is no link.
@MainActor
@Test(
    arguments: [
        (0, nil, [5], "continues at about p", "Goes on 5 commits down:\nabout p"),
        (1, nil, [5], "merges about p", "Goes on 4 commits down:\nabout p"),
        (3, nil, [5], "started from about p", "Goes on 2 commits down:\nabout p"),
        (5, nil, [3, 1, 0], "leads up to about d", "about d\nabout b\nabout a"),
        (5, 0, [0, 3, 1], "leads up to about a", "about a\nabout d\nabout b"),
        (5, 4, [3, 1, 0], "leads up to about d", "about d\nabout b\nabout a"),   // came from elsewhere
        (2, nil, [], "goes on below the commits loaded so far", nil)
    ] as [(Int, Int?, [Int], String, String?)])
func aCutLinesEndSaysWhereItLeads(row: Int, cameFrom: Int?, targets: [Int], text: String, tip: String?) {
    let jumps = GraphJumps(cuts), end = cuts[row].ends[0]
    #expect(jumps.targets(row: row, end: end, cameFrom: cameFrom) == targets)
    let line = jumps.lines(row: row, cameFrom: cameFrom).first
    #expect(
        line?.text == text && line?.more == max(targets.count - 1, 0) && line?.tip == tip
            && line?.leads == !targets.isEmpty)
    // At the other end, the end that leads back is found, so its words can be brought under the pointer.
    for target in targets {
        #expect(jumps.endBack(from: row, end: end, at: target).map { cuts[target].ends[$0].down } == !end.down)
    }
}

/// One line up has its distance for a tooltip, and words name a commit as its row does: a merged pull request by its
/// title, any other without its type.
@MainActor @Test(arguments: [("feat(x): more", nil, "More"), ("Merge pull request #1 from a/b", "fix: Less", "Less")])
func wordsNameACommitAsItsRowDoes(subject: String, title: String?, words: String) {
    var top = row("a", cutOut: [GraphCut(first: true, line: 1, to: "p")])
    (top.subject, top.title) = (subject, title)
    let line = GraphJumps([top, row("p", cutIn: 1)]).lines(row: 1).first
    #expect(line?.text == "leads up to \(words)" && line?.tip == "Goes on 1 commits up:\n\(words)")
    let cell = CommitCell()
    cell.show(top, graphWidth: 14, isHead: false, pushed: true)
    #expect(cell.subviews.flatMap(\.subviews).contains { ($0 as? NSTextField)?.stringValue == words })
}

/// A daemon that doesn't say where a cut line leads gives its end nothing to say and nowhere to go.
@MainActor @Test func anEndWithNoWordOfItsOtherEndSaysNothing() {
    let old = [row("a", cutOut: [GraphCut(first: true, line: 1)]), row("p", cutIn: 1)]
    let jumps = GraphJumps(old)
    for index in old.indices { #expect(jumps.lines(row: index).isEmpty) }
}

/// A row the list went to by itself is lit in the pointer's grey and goes out by itself, with or without motion; a
/// chosen row keeps its selection's look.
@MainActor
@Test(arguments: [(false, false, true), (false, true, true), (true, false, false)])
func aRowTheListWentToIsLitForAMoment(selected: Bool, reduced: Bool, lights: Bool) async throws {
    Motion.pinned = reduced
    defer { Motion.pinned = nil }
    let listRow = ListRowView()
    listRow.isSelected = selected
    listRow.flash()
    #expect(listRow.lit == lights)
    #expect(try await waitFor { !listRow.lit })
}

extension AppOfItsOwn {
    /// In the panel: a row with a cut line is a line taller and has its words as a link. A click takes the list to the
    /// commit they name, whose own words come to where the pointer is and lead back. Where several lines come to one
    /// commit a click offers them all, the one just left first; words for a commit not loaded are no link.
    @Test(arguments: [false, true]) func aCutLinesWordsLeadToItsOtherEndAndBack(reduced: Bool) async throws {
        Motion.pinned = reduced
        defer { Motion.pinned = nil }
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        vc.collapsed = []   // open, whatever another test left in the defaults
        rig.show(vc, 320, 500)
        vc.followWatches()
        let list = vc.graphOutline
        #expect(try await waitFor { !(list.numberOfRows < 1) })   // the project's one commit: the graph is up
        let hashes = (0...60).map { String(format: "%040x", $0) }   // 61 commits in a line, newest first
        var commits = hashes.indices.map { i in
            GraphCommit(
                hash: hashes[i], parents: i < 60 ? [hashes[i + 1]] : [], author: "", date: 0, subject: "c\(i)",
                refs: [], lane: 0, top: [], bottom: [])
        }
        commits[0].cutOut = [GraphCut(first: true, line: 1, to: hashes[40])]   // cut on their way to the 41st
        commits[1].cutOut = [GraphCut(first: true, line: 1, to: hashes[40])]
        commits[40].cutIn = 1
        commits[2].cutOut = [GraphCut(first: true, line: 2, to: "gone")]   // leads past the commits loaded
        vc.commits = commits
        vc.rebuildGraph()
        vc.graphHeight?.constant = 300   // a height of its own: one dragged in another test is a default too
        vc.graphHeight?.isActive = true
        vc.view.layoutSubtreeIfNeeded()
        func shows(_ row: Int) -> Bool { list.rows(in: list.visibleRect).contains(row) }
        func links(_ row: Int) -> [EndLink] {
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            list.layoutSubtreeIfNeeded()
            return list.view(atColumn: 0, row: row, makeIfNecessary: true).map(all)?.compactMap { $0 as? EndLink } ?? []
        }
        func place(_ link: EndLink) -> CGFloat {
            link.convert(NSPoint(x: 0, y: link.bounds.midY), to: list).y - list.visibleRect.minY
        }
        #expect(list.rect(ofRow: 0).height > list.rect(ofRow: 3).height && links(3).isEmpty && links(2).isEmpty)
        let link = try #require(links(0).first)
        let pointer = place(link)
        var lit: [Int] = []
        vc.light = { lit.append(list.row(for: $0)) }
        #expect(link.title == "started from c40")
        link.onClick?()
        #expect(
            try await waitFor { shows(40) && !shows(0) && links(40).first.map { abs(place($0) - pointer) < 2 } == true }
        )
        #expect(try await waitFor { lit == [40] })
        // Two lines come here: the one just left is named and offered first.
        #expect(links(40).map(\.title) == ["leads up to c0", "+1"])
        let line = try #require(vc.endLines[hashes[40]]?.first)
        let choices = vc.endChoices(line, of: hashes[40], under: pointer + list.visibleRect.minY)
        #expect(choices.map(\.title) == ["c0", "c1"])
        choices.first?.go()
        #expect(try await waitFor { shows(0) && !shows(40) })
    }

    /// Commits that stay where they are but whose cut lines change (another branch was checked out) are as tall as what
    /// they now show.
    @Test func aRowGrowsForWordsThatCameToIt() {
        let vc = SourceControlController(app: BareApp().app)
        _ = vc.view
        vc.collapsed = []
        vc.commits = [row("a", cutOut: []), row("p")]
        vc.rebuildGraph()
        let before = vc.graphOutline.rect(ofRow: 0).height
        vc.commits = [row("a", cutOut: [GraphCut(first: true, line: 1, to: "p")]), row("p", cutIn: 1)]
        vc.rebuildGraph()
        #expect(vc.graphOutline.rect(ofRow: 0).height > before)
    }
}
