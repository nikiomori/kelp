import Core
import Foundation

/// A commit's place in the graph: its lane and line, and the lines through its row. `GraphCommit` carries the same.
public struct GraphRow: Equatable, Sendable {
    public var lane: Int
    public var line: Int
    public var top: [[Int]] = []
    public var bottom: [[Int]] = []
    public var topLines: [Int] = []
    public var bottomLines: [Int] = []
    public var cutOut: [GraphCut] = []
    public var cutIn: Int?
}

extension Git {
    /// How many rows a line may run with no commit on it. With many branches open, most of a graph's lanes were lines
    /// on their way to a commit screens below, and the subjects had no room left.
    public static let graphReach = 8

    /// Lanes for commits in topological order (children before parents). A commit takes the lane that was waiting for it
    /// (or the first free one); its first parent continues there, other parents join their lane or open a new one.
    ///
    /// The `trunk` (the first parents of the commit checked out) holds the left lane, which no other line takes, and
    /// is drawn whole. Any other line whose parent is more than `reach` rows down holds no lane: it runs out under
    /// its commit (`cutOut`) and comes back at the parent (`cutIn`). A line has one number from its tip down its first
    /// parents, the same at both ends of a cut, and the trunk's is 0.
    public static func lanes(
        _ commits: [(hash: String, parents: [String])], trunk: Set<String> = [], reach: Int = .max
    ) -> [GraphRow] {
        let rowOf = Dictionary(commits.enumerated().map { ($1.hash, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = commits.contains { trunk.contains($0.hash) } ? 1 : 0
        var lanes: [(hash: String, line: Int)?] = Array(repeating: nil, count: kept)
        var lineOf: [String: Int] = [:], cutIn: [String: Int] = [:], lines = 0
        var out: [GraphRow] = []
        func free() -> Int {
            if let lane = lanes.indices.dropFirst(kept).first(where: { lanes[$0] == nil }) { return lane }
            lanes.append(nil)
            return lanes.count - 1
        }
        func newLine() -> Int {
            lines += 1
            return lines
        }
        for (row, commit) in commits.enumerated() {
            let onTrunk = trunk.contains(commit.hash)
            let waiting = lanes.indices.filter { lanes[$0]?.hash == commit.hash }
            let col = onTrunk ? 0 : waiting.first ?? free()
            let line = onTrunk ? 0 : lineOf[commit.hash] ?? newLine()
            var here = GraphRow(lane: col, line: line, cutIn: cutIn[commit.hash])
            for (lane, held) in lanes.enumerated() {
                guard let held else { continue }
                here.top.append([lane, held.hash == commit.hash ? col : lane])
                here.topLines.append(held.line)
            }
            for lane in waiting { lanes[lane] = nil }
            for (lane, held) in lanes.enumerated() {
                guard let held else { continue }
                here.bottom.append([lane, lane])
                here.bottomLines.append(held.line)
            }
            for (index, parent) in commit.parents.enumerated() {
                let first = index == 0
                // The first parent carries the commit's line on; another parent is a line of its own, merged in here.
                let edge = first ? line : trunk.contains(parent) ? 0 : lineOf[parent] ?? newLine()
                if !trunk.contains(parent), lineOf[parent] == nil { lineOf[parent] = edge }
                if (rowOf[parent] ?? .max) - row > reach, !(first && onTrunk) {
                    here.cutOut.append(GraphCut(first: first, line: edge, to: parent))
                    if cutIn[parent] == nil { cutIn[parent] = edge }
                    continue
                }
                // A parent that is already waiting is joined, except that a first parent waiting further right moves to
                // this lane. That way the trunk stays leftmost, and the right lane merges into it at the parent's row.
                if let at = lanes.firstIndex(where: { $0?.hash == parent }), let held = lanes[at], !first || at < col {
                    here.bottom.append([col, at])
                    here.bottomLines.append(held.line)
                    continue
                }
                let lane = first ? col : free()
                lanes[lane] = (parent, edge)
                here.bottom.append([col, lane])
                here.bottomLines.append(edge)
            }
            while lanes.count > kept, case .some(.none) = lanes.last { lanes.removeLast() }
            out.append(here)
        }
        return out
    }

    /// The first parents of the commit checked out, as far as the rows go: the line the graph keeps whole at its left.
    /// Empty when that commit isn't among the rows.
    static func trunk(_ rows: [(hash: String, parents: [String], refs: [String])]) -> Set<String> {
        let parentOf = Dictionary(rows.map { ($0.hash, $0.parents.first) }, uniquingKeysWith: { first, _ in first })
        var at = rows.first { $0.refs.contains { $0 == "HEAD" || $0.hasPrefix("HEAD -> ") } }?.hash
        var out: Set<String> = []
        while let hash = at, parentOf[hash] != nil, out.insert(hash).inserted { at = parentOf[hash] ?? nil }
        return out
    }
}
