// The ends of the graph's cut lines: where they stand in a row, and where a click on one leads.
import Core
import Foundation

/// The end of a line too long to draw whole, at a commit.
struct CutEnd: Equatable {
    /// Under the commit, on its way down to a parent. Otherwise above it, come back from a commit far above.
    var down: Bool
    /// Beside the dot, in a lane of its own, where the line straight under (or over) the dot is the commit's own.
    var side: Bool
    var line: Int
    /// For an end going down, the parent it leads to.
    var to: String?
}

extension GraphCommit {
    /// Whether a line comes straight down into the commit's dot, so a far line's end has to come in from the side.
    var hasLineAbove: Bool { top.contains([lane, lane]) }

    /// The ends of the lines cut at this commit: those going down, as `cutOut` has them, then the one come back.
    var ends: [CutEnd] {
        (cutOut ?? []).map { CutEnd(down: true, side: !$0.first, line: $0.line, to: $0.to) }
            + (cutIn.map { [CutEnd(down: false, side: hasLineAbove, line: $0, to: nil)] } ?? [])
    }

    /// The lane a side end runs to: the first with no line in that half of the row, so its dots never lie on
    /// another line.
    func sideLane(below: Bool) -> Int {
        let taken = Set((below ? bottom : top).flatMap { $0 })
        var free = lane + 1
        while taken.contains(free) { free += 1 }
        return free
    }

    /// How many lanes the row draws: its lines', and the lanes its side ends run to.
    var lanesDrawn: Int {
        let lines = ([lane] + top.flatMap { $0 } + bottom.flatMap { $0 }).max() ?? 0
        return max(lines, ends.filter(\.side).map { sideLane(below: $0.down) }.max() ?? 0) + 1
    }
}

/// Where the cut lines of the commits loaded lead: from an end at one commit to the row of its other end.
struct GraphJumps {
    private let commits: [GraphCommit]
    private let rows: [String: Int]
    /// For a commit, the rows above it whose lines were cut on their way to it, the nearest first.
    private let above: [String: [Int]]

    init(_ commits: [GraphCommit]) {
        self.commits = commits
        rows = Dictionary(commits.enumerated().map { ($1.hash, $0) }, uniquingKeysWith: { first, _ in first })
        var above: [String: [Int]] = [:]
        for (row, commit) in commits.enumerated() {
            for cut in commit.cutOut ?? [] { if let to = cut.to { above[to, default: []].insert(row, at: 0) } }
        }
        self.above = above
    }

    func row(of hash: String) -> Int? { rows[hash] }

    /// The row a click on this end goes to. An end going down has one: its parent's. Where several lines come back
    /// to one commit, the click goes back to `cameFrom` if its line is one of them, or else to the nearest. Nil when
    /// the other end isn't among the commits loaded.
    func target(row: Int, end: CutEnd, cameFrom: Int? = nil) -> Int? {
        guard commits.indices.contains(row) else { return nil }
        if end.down { return end.to.flatMap { rows[$0] } }
        let from = above[commits[row].hash] ?? []
        return cameFrom.flatMap { from.contains($0) ? $0 : nil } ?? from.first
    }

    /// At the row a click went to, the place in its `ends` of the end that leads back.
    func endBack(from row: Int, end: CutEnd, at target: Int) -> Int? {
        let ends = commits[target].ends
        return end.down ? ends.firstIndex { !$0.down } : ends.firstIndex { $0.down && $0.to == commits[row].hash }
    }

    /// What the end's tooltip says: how far its line goes on and to which commit, or that it goes on past the
    /// commits loaded. Nil when the daemon didn't say where the line leads.
    func words(row: Int, end: CutEnd, cameFrom: Int? = nil) -> String? {
        guard let target = target(row: row, end: end, cameFrom: cameFrom) else {
            return end.down && end.to != nil ? String(localized: "Goes on below the commits loaded so far") : nil
        }
        let count = abs(target - row), subject = commits[target].subject
        return end.down
            ? String(localized: "Goes on \(count) commits down:\n\(subject)")
            : String(localized: "Goes on \(count) commits up:\n\(subject)")
    }
}
