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

    /// The ends of the lines cut at this commit: the one come back from above, then those going down, as `cutOut` has
    /// them.
    var ends: [CutEnd] {
        (cutIn.map { [CutEnd(down: false, side: hasLineAbove, line: $0, to: nil)] } ?? [])
            + (cutOut ?? []).map { CutEnd(down: true, side: !$0.first, line: $0.line, to: $0.to) }
    }

    /// The words the commit's row reads: its subject without the type, and a merged pull request's title.
    var rowWords: String { CommitSubject(title ?? subject).text }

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

    /// The rows this end's line leads to: the parent's for one going down. Where lines come back from above, every
    /// commit they left, the nearest first; `cameFrom`, if it is one of them, goes before the rest, so the row names
    /// the commit the list was just at. Empty when the other end isn't among the commits loaded.
    func targets(row: Int, end: CutEnd, cameFrom: Int? = nil) -> [Int] {
        guard commits.indices.contains(row) else { return [] }
        if end.down { return end.to.flatMap { rows[$0] }.map { [$0] } ?? [] }
        let from = above[commits[row].hash] ?? []
        guard let cameFrom, from.contains(cameFrom) else { return from }
        return [cameFrom] + from.filter { $0 != cameFrom }
    }

    /// At the row a click went to, the place in its `ends` of the end that leads back.
    func endBack(from row: Int, end: CutEnd, at target: Int) -> Int? {
        commits[target].ends.firstIndex { end.down ? !$0.down : $0.down && $0.to == commits[row].hash }
    }

    /// What the row says of its cut lines, a line of words for each end. An end says nothing when the daemon didn't
    /// say where its line leads.
    func lines(row: Int, cameFrom: Int? = nil) -> [EndLine] {
        let commit = commits[row]
        return commit.ends.enumerated().compactMap { place, end in
            let targets = targets(row: row, end: end, cameFrom: cameFrom)
            var line = EndLine(end: place, down: end.down, ink: GraphView.ink(end.line, lane: commit.lane))
            guard let first = targets.first else {
                guard end.down, end.to != nil else { return nil }
                line.text = String(localized: "goes on below the commits loaded so far")
                return line
            }
            let words = commits[first].rowWords
            line.text =
                if !end.down {
                    String(localized: "leads up to \(words)")
                } else if end.side {
                    String(localized: "merges \(words)")
                } else if commits[first].line == end.line {
                    String(localized: "continues at \(words)")
                } else {
                    String(localized: "started from \(words)")
                }
            line.leads = true
            line.more = targets.count - 1
            let count = abs(first - row)
            line.tip =
                if targets.count > 1 {
                    targets.map { commits[$0].rowWords }.joined(separator: "\n")
                } else if end.down {
                    String(localized: "Goes on \(count) commits down:\n\(words)")
                } else {
                    String(localized: "Goes on \(count) commits up:\n\(words)")
                }
            return line
        }
    }
}

/// The line of words a row has for the end of a cut line: what the line is to the commit, and the commit it leads to.
struct EndLine: Equatable {
    /// The end's place in the commit's `ends`.
    var end: Int
    var down: Bool
    /// The line's place in the graph's colours, which its arrow takes.
    var ink: Int
    var text = "", tip: String?
    /// Whether the other end is loaded, so the words are a link to it.
    var leads = false
    /// How many more lines come to the commit than the one the words name.
    var more = 0
}
