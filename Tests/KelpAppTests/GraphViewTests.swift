import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinGit
@testable import DesignKit
@testable import KelpKit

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
    let drawn = ([commit.lane] + commit.top.flatMap { $0 }).map(GraphView.x).max() ?? 0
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

/// A commit's graph as its row draws it, with the pointer on the row or not.
@MainActor private func graph(_ commit: GraphCommit, awake: Bool = false) -> GraphView {
    let view = GraphView()
    view.frame = NSRect(x: 0, y: 0, width: GraphView.width(lanes: commit.lanesDrawn), height: CommitCell.lineHeight)
    view.commit = commit
    view.awake = awake
    return view
}

/// Whether each point down `lane` (the commit's own unless given) is painted, from under the dot to the row's foot.
@MainActor private func painted(_ commit: GraphCommit, awake: Bool = false, lane: Int? = nil) throws -> [Bool] {
    let view = graph(commit, awake: awake)
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let scale = CGFloat(rep.pixelsHigh) / view.bounds.height
    let x = Int(GraphView.x(lane ?? commit.lane) * scale), under = Int((view.bounds.height / 2 + 5) * scale)
    return (under..<rep.pixelsHigh).map { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 }
}

/// A line that runs out under its commit is drawn in dots, which say it goes on: paint and gaps down the lane, where
/// a whole line is paint all the way.
@MainActor @Test func aLineThatRunsOutIsDrawnInDots() throws {
    let whole = try painted(row(bottom: [[0, 0]]))
    #expect(!whole.contains(false))
    let cut = try painted(row(cutOut: [GraphCut(first: true, line: 0)]))
    #expect(cut.contains(true) && cut.contains(false))
    #expect(try !painted(row()).contains(true))   // and a commit with no parent drawn has nothing under it
}

/// A line that joins or leaves a commit from the side ends in the first lane with no line in that half of the row, so
/// its dots never lie on another line; a line in the row's other half doesn't push it.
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
/// and the end's dots are in the lane after it.
@MainActor @Test func aSideEndIsDrawnInTheOpen() throws {
    let merge = row(bottom: [[0, 0], [1, 1]], bottomLines: [0, 2], cutOut: [GraphCut(first: false, line: 3)])
    #expect(try !painted(merge, lane: 1).contains(false))   // the line beside the dot, whole
    #expect(try painted(merge, lane: 2).contains(true))   // the end, past it
    #expect(try !painted(row(bottom: [[0, 0], [1, 1]]), lane: 2).contains(true))   // nothing there without one
}

/// The ends of a commit's cut lines, in the order its row keeps them: those going down, straight for the first
/// parent's and from the side for another's, then the one come back, from the side where a line arrives straight.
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
            [CutEnd(down: true, side: false, line: 0, to: "p"), CutEnd(down: false, side: true, line: 2)]
        )
    ])
func aCommitsCutLinesHaveTheirEnds(commit: GraphCommit, ends: [CutEnd]) {
    #expect(commit.ends == ends)
}

/// Five commits: the lines of `a` and `b` are cut on their way to `p`, and `c`'s leads to a commit not loaded.
private let cuts = [
    row("a", cutOut: [GraphCut(first: true, line: 1, to: "p")]),
    row("b", cutOut: [GraphCut(first: false, line: 2, to: "p")]),
    row("c", cutOut: [GraphCut(first: true, line: 3, to: "gone")]), row("x"), row("p", cutIn: 1)
]

/// A click on a cut line's end goes to its other end: down to the parent, and up to where the list came from when
/// that line ends here too, or else to the nearest commit whose line does. With the other end not loaded it goes
/// nowhere. The tooltip says the same: how far, which way and to what.
@MainActor
@Test(
    arguments: [
        (0, nil, 4, "Goes on 4 commits down:\nabout p"), (1, nil, 4, "Goes on 3 commits down:\nabout p"),
        (4, nil, 1, "Goes on 3 commits up:\nabout b"), (4, 0, 0, "Goes on 4 commits up:\nabout a"),
        (4, 3, 1, "Goes on 3 commits up:\nabout b"),   // came from a commit whose line doesn't end here
        (2, nil, nil, "Goes on below the commits loaded so far")
    ] as [(Int, Int?, Int?, String)])
func aCutLinesEndLeadsToItsOtherEnd(row: Int, cameFrom: Int?, target: Int?, words: String) {
    let jumps = GraphJumps(cuts), end = cuts[row].ends[0]
    #expect(jumps.target(row: row, end: end, cameFrom: cameFrom) == target)
    #expect(jumps.words(row: row, end: end, cameFrom: cameFrom) == words)
    // At the other end, the end that leads back is found, so it can be brought under the pointer.
    if let target {
        #expect(jumps.endBack(from: row, end: end, at: target).map { cuts[target].ends[$0].down } == !end.down)
    }
}

/// A daemon that doesn't say where a cut line leads gives its end nothing to say and nowhere to go.
@MainActor @Test func anEndWithNoWordOfItsOtherEndSaysNothing() {
    let old = [row("a", cutOut: [GraphCut(first: true, line: 1)]), row("p", cutIn: 1)]
    let jumps = GraphJumps(old)
    for index in old.indices {
        #expect(jumps.target(row: index, end: old[index].ends[0]) == nil)
        #expect(jumps.words(row: index, end: old[index].ends[0]) == nil)
    }
}

/// With the pointer on the row, a cut line's end is drawn whole, to a tip: paint with no gap from under the dot
/// almost to the row's foot, where at rest it is dots.
@MainActor @Test func theEndUnderThePointerIsAWholeLine() throws {
    let commit = row(cutOut: [GraphCut(first: true, line: 0)])
    let awake = try painted(commit, awake: true), rest = try painted(commit)
    #expect(!awake.dropLast(awake.count / 3).contains(false))
    #expect(rest.dropLast(rest.count / 3).contains(false))
}

/// A click anywhere in the graph's part of a row means the nearest of its ends, the one above the dot or the one
/// under it; a row without ends, or a file's row under a commit, has none. The end's own room is its tooltip's.
@MainActor @Test func aClickInTheGraphMeansTheNearestEnd() {
    let both = graph(row(top: [[0, 0]], cutOut: [GraphCut(first: true, line: 0)], cutIn: 2))
    let high = NSPoint(x: both.bounds.maxX - 1, y: 2), low = NSPoint(x: 1, y: both.bounds.maxY - 2)
    #expect(both.end(at: high) == 1 && both.end(at: low) == 0)
    #expect(graph(row(cutIn: 2)).end(at: low) == 0)   // one end: wherever the click is
    #expect(graph(row()).end(at: low) == nil)
    let file = graph(row(cutIn: 2))
    file.through = []
    #expect(file.end(at: low) == nil)
    both.endWords = { ["down", "up"][$0] }
    let under = NSPoint(x: GraphView.x(0), y: both.bounds.maxY - 2)
    #expect(both.view(both, stringForToolTip: 0, point: under, userData: nil) == "down")
    #expect(both.view(both, stringForToolTip: 0, point: NSPoint(x: both.bounds.maxX + 9, y: 2), userData: nil) == "")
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
    /// In the panel: a click on the end of a cut line takes the list to the line's other end, which comes to where
    /// the pointer is, and lights its row; a click there leads back. A click on the row's words is the list's own, and
    /// so is one on an end whose other end isn't loaded.
    @Test func aClickOnACutLinesEndGoesToItsOtherEndAndBack() async throws {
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
        commits[0].cutOut = [GraphCut(first: true, line: 1, to: hashes[40])]   // cut on its way to the 41st
        commits[40].cutIn = 1
        commits[1].cutOut = [GraphCut(first: true, line: 2, to: "gone")]   // leads past the commits loaded
        vc.commits = commits
        vc.rebuildGraph()
        vc.graphHeight?.constant = 200   // a height of its own: one dragged in another test is a default too
        vc.graphHeight?.isActive = true
        vc.view.layoutSubtreeIfNeeded()
        func shows(_ row: Int) -> Bool { list.rows(in: list.visibleRect).contains(row) }
        func click(row: Int, x: CGFloat, y: CGFloat) throws -> Bool {
            let place = list.convert(NSPoint(x: x, y: list.rect(ofRow: row).minY + y), to: nil)
            let event = try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: place, modifierFlags: [], timestamp: 0,
                    windowNumber: list.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 1))
            return list.onMouseDown?(event) ?? false
        }
        let lane = GraphView.leading + GraphView.x(0), under = GraphView.anchor(down: true)
        #expect(vc.endFollows(0, of: hashes[0]) && !vc.endFollows(0, of: hashes[1]))
        #expect(try !click(row: 0, x: 200, y: under) && !shows(40))   // on the words: the list's own click
        #expect(try !click(row: 1, x: lane, y: under) && !shows(40))   // nowhere to go
        let pointer = list.rect(ofRow: 0).minY + under - list.visibleRect.minY   // how far down the list it is
        #expect(try click(row: 0, x: lane, y: under) && shows(40))
        #expect((list.rowView(atRow: 40, makeIfNecessary: false) as? ListRowView)?.lit == true)
        // The end that leads back is where the pointer is.
        let back = list.rect(ofRow: 40).minY + GraphView.anchor(down: false) - list.visibleRect.minY
        #expect(abs(back - pointer) < 1)
        #expect(vc.endWords(0, of: hashes[40]) == "Goes on 40 commits up:\nc0")
        #expect(try click(row: 40, x: lane, y: GraphView.anchor(down: false)) && shows(0) && !shows(40))
    }
}
