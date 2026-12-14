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
    nonisolated static func ink(_ line: Int?, lane: Int) -> Int {
        guard let line else { return lane % inks }
        return line == 0 ? 0 : 1 + (line - 1) % (inks - 1)
    }
    /// How many colours there are, for what works out a line's without drawing it.
    nonisolated static let inks = 8

    var commit: GraphCommit? { didSet { needsLayout = true } }   // its ends' tooltips and hands move with it
    var isHead = false
    /// Under an expanded commit, only these lines are drawn, straight down.
    var through: [GraphLine]?
    /// With the pointer on the row, the ends of its cut lines show as whole lines with a tip, the way they go on.
    var awake = false { didSet { if awake != oldValue { needsDisplay = true } } }
    /// What the end at this place in the commit's `ends` says under the pointer, and whether a click follows it.
    var endWords: ((Int) -> String?)?
    var endFollows: ((Int) -> Bool)?
    override var isFlipped: Bool { true }
    /// The dot's height in the row: on the commit's words, above its branch line.
    private var mid: CGFloat { min(bounds.height, CommitCell.lineHeight) / 2 }
    /// How far down its row an end is found, which is where the pointer meets it after the list went to it.
    static func anchor(down: Bool) -> CGFloat { CommitCell.lineHeight / 2 * (down ? 1.75 : 0.5) }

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
        for end in commit.ends { draw(end, of: commit) }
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

    /// The end of a line too long to draw whole. At rest it is dots to the row's edge, which say the line goes on:
    /// straight under (or over) the dot, or from its side to the first free lane where that way is the commit's own
    /// line. Under the pointer it is the line whole, a line's width short of the edge, with a tip the way it goes.
    private func draw(_ end: CutEnd, of commit: GraphCommit) {
        let (path, stop) = course(end, of: commit, awake: awake)
        Self.color(Self.ink(end.line, lane: commit.lane)).setStroke()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        guard awake else {
            path.setLineDash([1.5, 2.6], count: 2, phase: 0)
            path.stroke()
            return
        }
        let back: CGFloat = end.down ? -3.2 : 3.2
        path.move(to: NSPoint(x: stop.x - 3, y: stop.y + back))
        path.line(to: stop)
        path.line(to: NSPoint(x: stop.x + 3, y: stop.y + back))
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func course(_ end: CutEnd, of commit: GraphCommit, awake: Bool) -> (path: NSBezierPath, stop: NSPoint) {
        let mid = mid, x = Self.x(commit.lane), path = NSBezierPath()
        let to = end.side ? Self.x(commit.sideLane(below: end.down)) : x
        let edge: CGFloat =
            switch (end.down, end.side, awake) {
            case (true, false, false): min(bounds.height, mid * 2 + 4)
            case (true, false, true): min(bounds.height - 1.5, mid * 2 + 2)
            case (true, true, _): mid * 2 - (awake ? 1 : 0)
            case (false, _, _): awake ? 1.5 : 0
            }
        let stop = NSPoint(x: to, y: edge)
        path.move(to: NSPoint(x: x, y: mid))
        if end.side {
            path.curve(
                to: stop, controlPoint1: NSPoint(x: x + (to - x) * 0.55, y: mid),
                controlPoint2: NSPoint(x: to, y: mid * (end.down ? 1.25 : 0.75)))
        } else {
            path.line(to: stop)
        }
        return (path, stop)
    }

    /// The room an end takes in the row: its lane's width for one straight under or over the dot, and from the dot's
    /// side to its own lane for one beside it. The pointer is a hand there, and the tooltip is the end's.
    func rect(of end: CutEnd, in commit: GraphCommit) -> NSRect {
        let mid = mid, x = Self.x(commit.lane), half = Self.step / 2
        let to = end.side ? Self.x(commit.sideLane(below: end.down)) : x
        let top = end.down ? mid : 0, bottom = end.down ? min(bounds.height, mid * 2 + 4) : mid
        return NSRect(x: end.side ? x + half : x - half, y: top, width: max(to - x, Self.step), height: bottom - top)
    }

    /// The end a click at `point` means, as its place in the commit's `ends`: the nearest, anywhere in the graph's
    /// part of the row, since an end is a small thing to hit.
    func end(at point: NSPoint) -> Int? {
        guard let commit, through == nil else { return nil }
        func far(_ end: CutEnd) -> CGFloat {
            let box = rect(of: end, in: commit)
            return hypot(max(box.minX - point.x, 0, point.x - box.maxX), max(box.minY - point.y, 0, point.y - box.maxY))
        }
        let ends = commit.ends
        return ends.indices.min { far(ends[$0]) < far(ends[$1]) }
    }

    override func layout() {
        super.layout()
        removeAllToolTips()
        window?.invalidateCursorRects(for: self)
        guard let commit, through == nil else { return }
        for end in commit.ends { addToolTip(rect(of: end, in: commit), owner: self, userData: nil) }
    }

    override func resetCursorRects() {
        guard let commit, through == nil else { return }
        for (index, end) in commit.ends.enumerated() where endFollows?(index) == true {
            addCursorRect(rect(of: end, in: commit), cursor: .pointingHand)
        }
    }
}

extension GraphView: NSViewToolTipOwner {
    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?
    ) -> String {
        guard let commit, let index = commit.ends.firstIndex(where: { rect(of: $0, in: commit).contains(point) })
        else { return "" }
        return endWords?(index) ?? ""
    }
}
