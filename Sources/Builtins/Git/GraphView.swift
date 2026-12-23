// The lane graph beside the commits: a row's lines and dot, and what a row's lines say about its width and colours.
import AppKit
import Core
import DesignKit
import KelpKit

/// A line running through a row: its lane, and its colour's place in `GraphView.colors`.
struct GraphLine: Hashable {
    var lane: Int
    var ink: Int
}

extension GraphCommit {
    /// The place of the commit's line in the graph's colours.
    var ink: Int { GraphView.ink(line, lane: lane) }
    var topInks: [Int] { top.indices.map { GraphView.ink(topLines?.at($0), lane: top[$0].first ?? lane) } }
    var bottomInks: [Int] { bottom.indices.map { GraphView.ink(bottomLines?.at($0), lane: bottom[$0].last ?? lane) } }

    /// The lines that run on below the commit, left to right, which its files' rows carry on.
    var below: [GraphLine] {
        var seen: Set<Int> = []
        let inks = bottomInks
        return bottom.indices.compactMap { index in
            guard let lane = bottom[index].last, seen.insert(lane).inserted else { return nil }
            return GraphLine(lane: lane, ink: inks[index])
        }
        .sorted { $0.lane < $1.lane }
    }
}

extension Array {
    fileprivate func at(_ index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// One row of the history graph: lines from the row above to the dot, and from the dot to the row below.
final class GraphView: NSView {
    static let maxLanes = 6
    static let step: CGFloat = 11, inset: CGFloat = 7
    /// Where a commit's graph starts in its row: at the panel's inset, so the subjects start under the section's title.
    static let leading = Metrics.inset
    static let colors: [NSColor] = [
        .dynamic(light: .systemBlue, dark: .textBlue), .systemPurple, .needsYou, .systemTeal,
        .systemPink, .systemGreen, .systemIndigo, .systemBrown
    ]
    static func width(lanes: Int) -> CGFloat { inset * 2 + CGFloat(max(lanes, 1) - 1) * step }
    /// Lanes past the last share it, so a row with more lines than fit never draws over its words.
    static func x(_ lane: Int, of most: Int = maxLanes) -> CGFloat { inset + CGFloat(min(lane, most - 1)) * step }
    static func color(_ ink: Int) -> NSColor { colors[ink % colors.count] }
    /// The lines' colours at a strength text can be read in (4.5:1 on the panel, in both appearances), for the names of
    /// the branches and tags on a line's commits. The system colours are made for lines and dots.
    static let textColors: [NSColor] = [
        .textBlue, .textPurple, .textOrange,
        .dynamic(light: NSColor(hex: 0x00707D), dark: .systemTeal),
        .dynamic(light: NSColor(hex: 0xC2185B), dark: NSColor(hex: 0xFF6FA8)),
        .textGreen,
        .dynamic(light: NSColor(hex: 0x4B3FC4), dark: NSColor(hex: 0x9D97FF)),
        .dynamic(light: NSColor(hex: 0x7A5230), dark: NSColor(hex: 0xC9A27E))
    ]
    static func textColor(_ ink: Int) -> NSColor { textColors[ink % textColors.count] }
    /// A line's place in the colours. The first is the branch checked out's alone, and the other lines take the rest
    /// in turn, so two branches stacked in one lane differ. Without a line (an older daemon), the lane's colour.
    nonisolated static func ink(_ line: Int?, lane: Int) -> Int {
        guard let line else { return lane % inks }
        return line == 0 ? 0 : 1 + (line - 1) % (inks - 1)
    }
    /// How many colours there are, for what works out a line's without drawing it.
    nonisolated static let inks = 8

    var commit: GraphCommit?
    var isHead = false
    /// How many lanes fit: the panel's few, or what a wide page has room for.
    var most = GraphView.maxLanes
    private func at(_ lane: Int) -> CGFloat { Self.x(lane, of: most) }
    /// Under an expanded commit, only these lines are drawn, straight down.
    var through: [GraphLine]?
    /// How far down the row the words of an end are, by its place in the commit's `ends`: an arrow going down ends
    /// beside its words.
    var wordsAt: [Int: CGFloat] = [:]
    override var isFlipped: Bool { true }
    /// The dot's height in the row: on the commit's words, above its branch line.
    private var mid: CGFloat { min(bounds.height, CommitCell.lineHeight) / 2 }

    init() {
        super.init(frame: .zero)
        clipsToBounds = true   // a far line's end beside the last lane stops at the graph's edge, before the words
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if let through {
            for line in through { segment([line.lane, line.lane], from: 0, to: bounds.height, ink: line.ink) }
            return
        }
        guard let commit else { return }
        let mid = mid
        for (lanes, ink) in zip(commit.top, commit.topInks) { segment(lanes, from: 0, to: mid, ink: ink) }
        for (lanes, ink) in zip(commit.bottom, commit.bottomInks) {
            segment(lanes, from: mid, to: bounds.height, ink: ink)
        }
        for (place, end) in commit.ends.enumerated() { draw(end, of: commit, beside: wordsAt[place]) }
        let center = at(commit.lane), col = Self.color(commit.ink)
        if isHead {
            let ring = NSBezierPath(ovalIn: NSRect(x: center - 4.5, y: mid - 4.5, width: 9, height: 9))
            NSColor.windowBackgroundColor.setFill()
            ring.fill()
            ring.lineWidth = 2
            col.setStroke()
            ring.stroke()
        } else {
            col.setFill()
            NSBezierPath(ovalIn: NSRect(x: center - 3.5, y: mid - 3.5, width: 7, height: 7)).fill()
        }
    }

    /// A line from `lanes[0]` at `y0` to `lanes[1]` at `y1`: straight down in one lane, curving between two.
    private func segment(_ lanes: [Int], from y0: CGFloat, to y1: CGFloat, ink: Int) {
        guard lanes.count == 2 else { return }
        let x0 = at(lanes[0]), x1 = at(lanes[1]), path = NSBezierPath()
        path.move(to: NSPoint(x: x0, y: y0))
        if x0 == x1 {
            path.line(to: NSPoint(x: x1, y: y1))
        } else {
            path.curve(
                to: NSPoint(x: x1, y: y1), controlPoint1: NSPoint(x: x0, y: (y0 + y1) / 2),
                controlPoint2: NSPoint(x: x1, y: (y0 + y1) / 2))
        }
        path.lineWidth = 1.5
        Self.color(ink).setStroke()
        path.stroke()
    }

    /// The end of a line too long to draw whole: an arrow the way the line goes on, straight under (or over) the dot,
    /// or from its side to the first free lane where that way is the commit's own line. One going down reaches to
    /// `words`, the middle of what the row says of it.
    private func draw(_ end: CutEnd, of commit: GraphCommit, beside words: CGFloat?) {
        let mid = mid, x = at(commit.lane), path = NSBezierPath(), tip: CGFloat = 3
        let to = end.side ? at(commit.sideLane(below: end.down)) : x
        let stop = NSPoint(x: to, y: end.down ? min(bounds.height - 1.5, (words ?? mid * 2 - 1) + tip) : 1.5)
        path.move(to: NSPoint(x: x, y: mid))
        if end.side {
            let turned = NSPoint(x: to, y: end.down ? min(stop.y, mid * 2 - 1) : stop.y)
            path.curve(
                to: turned, controlPoint1: NSPoint(x: x + (to - x) * 0.55, y: mid),
                controlPoint2: NSPoint(x: to, y: mid * (end.down ? 1.25 : 0.75)))
        }
        path.line(to: stop)
        let back = end.down ? -tip : tip
        path.move(to: NSPoint(x: stop.x - tip, y: stop.y + back))
        path.line(to: stop)
        path.line(to: NSPoint(x: stop.x + tip, y: stop.y + back))
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        Self.color(Self.ink(end.line, lane: commit.lane)).setStroke()
        path.stroke()
    }
}
