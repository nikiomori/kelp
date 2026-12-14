import AppKit
import Core
import Testing

@testable import BuiltinGit
@testable import KelpKit

private func row(
    lane: Int = 0, top: [[Int]] = [], bottom: [[Int]] = [], line: Int? = 0, bottomLines: [Int]? = nil,
    cutOut: [GraphCut]? = nil, cutIn: Int? = nil
) -> GraphCommit {
    GraphCommit(
        hash: "h", parents: [], author: "", date: 0, subject: "s", refs: [], lane: lane, top: top, bottom: bottom,
        line: line, bottomLines: bottomLines, cutOut: cutOut, cutIn: cutIn)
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

/// Whether each point down the row's lane is painted, from under the dot to the row's foot.
@MainActor private func painted(_ commit: GraphCommit) throws -> [Bool] {
    let view = GraphView()
    view.frame = NSRect(x: 0, y: 0, width: GraphView.width(lanes: 2), height: CommitCell.lineHeight)
    view.commit = commit
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let scale = CGFloat(rep.pixelsHigh) / view.bounds.height
    let x = Int(GraphView.x(commit.lane) * scale), under = Int((view.bounds.height / 2 + 5) * scale)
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
