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

    /// Whether a line comes straight down into the commit's dot, so a far line's end has to come in from the side.
    var hasLineAbove: Bool { top.contains([lane, lane]) }

    /// How many lanes the row draws: its lines', and one more for a far line's end beside the dot.
    var lanesDrawn: Int {
        let lines = ([lane] + top.flatMap { $0 } + bottom.flatMap { $0 }).max() ?? 0
        let beside = (cutOut ?? []).contains { !$0.first } || (cutIn != nil && hasLineAbove)
        return max(lines, beside ? lane + 1 : 0) + 1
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
        .systemBlue, .systemPurple, .systemOrange, .systemTeal, .systemPink, .systemGreen, .systemIndigo, .systemBrown
    ]
    static func width(lanes: Int) -> CGFloat { inset * 2 + CGFloat(max(lanes, 1) - 1) * step }
    /// Lanes past the last share it, so a row with more lines than fit never draws over its words.
    static func x(_ lane: Int) -> CGFloat { inset + CGFloat(min(lane, maxLanes - 1)) * step }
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
    static func ink(_ line: Int?, lane: Int) -> Int {
        guard let line else { return lane % colors.count }
        return line == 0 ? 0 : 1 + (line - 1) % (colors.count - 1)
    }

    var commit: GraphCommit?
    var isHead = false
    /// Under an expanded commit, only these lines are drawn, straight down.
    var through: [GraphLine]?
    override var isFlipped: Bool { true }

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
        let mid = min(bounds.height, CommitCell.lineHeight) / 2   // on the commit's words, above its branch line
        for (lanes, ink) in zip(commit.top, commit.topInks) { segment(lanes, from: 0, to: mid, ink: ink) }
        for (lanes, ink) in zip(commit.bottom, commit.bottomInks) {
            segment(lanes, from: mid, to: bounds.height, ink: ink)
        }
        drawCuts(commit, mid: mid)
        let center = Self.x(commit.lane), col = Self.color(commit.ink)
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
        let x0 = Self.x(lanes[0]), x1 = Self.x(lanes[1]), path = NSBezierPath()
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

    /// The ends of the lines too long to draw whole, in dots, which say the line goes on. Under the commit, the line
    /// to its first parent runs out straight down, and another parent's leaves to the side, as a merged line comes
    /// in. Above it, a far child's line comes back: straight down, or from the side when a line is there already.
    private func drawCuts(_ commit: GraphCommit, mid: CGFloat) {
        let x = Self.x(commit.lane), side = x + Self.step, bend = x + Self.step / 2
        for cut in commit.cutOut ?? [] {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: mid))
            if cut.first {
                path.line(to: NSPoint(x: x, y: min(bounds.height, mid * 2 + 4)))
            } else {
                path.curve(
                    to: NSPoint(x: side, y: mid * 2), controlPoint1: NSPoint(x: bend, y: mid),
                    controlPoint2: NSPoint(x: side, y: mid * 1.25))
            }
            dotted(path, ink: Self.ink(cut.line, lane: commit.lane))
        }
        guard let line = commit.cutIn else { return }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: mid))
        if commit.hasLineAbove {
            path.curve(
                to: NSPoint(x: side, y: 0), controlPoint1: NSPoint(x: bend, y: mid),
                controlPoint2: NSPoint(x: side, y: mid * 0.75))
        } else {
            path.line(to: NSPoint(x: x, y: 0))
        }
        dotted(path, ink: Self.ink(line, lane: commit.lane))
    }

    private func dotted(_ path: NSBezierPath, ink: Int) {
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.setLineDash([1.5, 2.6], count: 2, phase: 0)
        Self.color(ink).setStroke()
        path.stroke()
    }
}
