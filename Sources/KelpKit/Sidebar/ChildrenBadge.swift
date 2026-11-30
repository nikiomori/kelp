import AppKit
import Core
import DesignKit

/// On an agent's row, a dot for each agent it started and each of its own subagents, so they take no rows of their own
/// and don't compete with the name. It shows up to four dots. Past that, it shows one dot for the most urgent and how
/// many are at work. With the pointer over it the hover card lists them, and a click brings the card up at once.
@MainActor
final class ChildrenBadge: PointerControl {
    /// The kinds of dot, in the order they stand. A filled dot is working and a hollow one is finished. The two that
    /// want someone are coloured.
    enum Pip: Int, Comparable {
        case failed, asks, browses, works, finished
        static func < (lhs: Pip, rhs: Pip) -> Bool { lhs.rawValue < rhs.rawValue }
    }
    static let mostPips = 4
    private let pips = PipsView(), count = NSTextField(labelWithString: "")
    /// The subagents that a built-in's mark lights in `browsingColor`, because they acted on a page lately
    /// (`RowMark.lights`).
    var browsing: Set<String> = []
    var browsingColor: NSColor {
        get { pips.lit }
        set { pips.lit = newValue }
    }

    init() {
        super.init(frame: .zero)
        count.font = .uiDigits(TextSize.caption, weight: .medium)
        count.textColor = .secondaryLabelColor
        let row = NSStackView(views: [pips, count])
        row.spacing = Metrics.lineGap
        pin(row, inset: NSEdgeInsets(top: Self.edge, left: Self.edge, bottom: Self.edge, right: Self.edge))
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        layer?.cornerRadius = Metrics.radiusXS
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    /// The row lines up the dots and the number, not the 2 pt of hover grey round them, as it does a button's glyph.
    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: Self.edge, bottom: 0, right: Self.edge)
    }
    private static let edge: CGFloat = 2

    /// The status the badge shows for an agent. An agent that a plan limit stopped hasn't finished, whatever its status
    /// says, when Kelp isn't continuing it by itself, because someone has to decide.
    static func status(_ session: Session) -> AgentStatus {
        session.status == .done && session.limitHit != nil && session.continueAt == nil
            ? .waiting : session.shownStatus
    }

    /// The dots for what runs under an agent, and the number beside them when they don't fit. A turn's finished
    /// subagents show only beside one still at work. A started agent lives on until its parent ends, so it always
    /// shows.
    static func marks(kids: [Session], running: [Subagent], finished: [Subagent], browsing: Set<String> = []) -> (
        pips: [Pip], count: Int?
    ) {
        guard !kids.isEmpty || !running.isEmpty else { return ([], nil) }
        let started: [Pip] = kids.map {
            switch status($0) {
            case .waiting: .asks
            case .error: .failed
            case .working: .works
            default: .finished
            }
        }
        let all =
            (started + running.map { $0.asks == true ? .asks : browsing.contains($0.id) ? .browses : .works }
            + (running.isEmpty ? [] : finished.map { _ in .finished })).sorted()
        if all.count <= mostPips { return (all, nil) }
        let atWork = all.count { $0 != .finished }
        return (Array(all.prefix(1)), atWork > 0 ? atWork : all.count)
    }

    func show(_ kids: [Session], running: [Subagent], finished: [Subagent]) {
        let marks = Self.marks(kids: kids, running: running, finished: finished, browsing: browsing)
        isHidden = marks.pips.isEmpty
        pips.pips = marks.pips
        if !count.isHidden, let old = Int(count.stringValue), let new = marks.count, old != new {
            count.roll(up: new > old)
        }
        count.isHidden = marks.count == nil
        count.stringValue = marks.count.map(String.init) ?? ""
        // Its words are read only while it shows: putting them together on every row's update cost a quarter of it.
        guard !isHidden else { return }
        let done = finished.count + kids.count { Self.status($0) == .done }
        setAccessibilityLabel(String(localized: "\(kids.count + running.count) at work, \(done) finished"))
    }

}

/// The dots themselves. They are layers, so a fill fades in and out (`Motion.appear`) instead of switching.
@MainActor
final class PipsView: NSView {
    private static let side: CGFloat = 5, gap: CGFloat = 2
    var pips: [ChildrenBadge.Pip] = [] {
        didSet {
            guard pips != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    private var dots: [CALayer] = []
    /// The colour of a lit dot (`Pip.browses`), which is the agent's colour.
    var lit: NSColor = .systemPurple { didSet { if lit != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Returns the column and line of dot `index` among `count`, with the first line on top. Dots go two to a line, so
    /// four dots make a 12 pt square and leave the name its width.
    static func cell(_ index: Int, of count: Int) -> (column: Int, line: Int) {
        count <= 2 ? (index, 0) : (index % 2, index / 2)
    }
    static func grid(_ count: Int) -> (columns: Int, lines: Int) {
        count <= 2 ? (count, count > 0 ? 1 : 0) : (2, (count + 1) / 2)
    }

    override var intrinsicContentSize: NSSize {
        let grid = Self.grid(pips.count), step = Self.side + Self.gap
        return NSSize(
            width: max(0, CGFloat(grid.columns) * step - Self.gap),
            height: max(0, CGFloat(grid.lines) * step - Self.gap))
    }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {   // the appearance is current here
        addDots()
        CATransaction.begin()
        if Motion.reduced {
            CATransaction.setDisableActions(true)
        } else {
            CATransaction.setAnimationDuration(Motion.appear)
        }
        for (index, dot) in dots.enumerated() {
            dot.isHidden = index >= pips.count
            if index < pips.count { paint(dot, pips[index]) }
        }
        CATransaction.commit()
    }

    /// Puts each dot in its cell. The layer's origin is at the bottom, so the first line is the top one.
    private func place() {
        let lines = Self.grid(pips.count).lines, step = Self.side + Self.gap
        for (index, dot) in dots.enumerated() where index < pips.count {
            let cell = Self.cell(index, of: pips.count)
            dot.frame = NSRect(
                x: CGFloat(cell.column) * step, y: CGFloat(lines - 1 - cell.line) * step, width: Self.side,
                height: Self.side)
        }
    }

    private func addDots() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while dots.count < pips.count {
            let dot = CALayer()
            dot.cornerRadius = Self.side / 2
            dot.shadowOffset = .zero
            dot.shadowRadius = 2
            layer?.addSublayer(dot)
            dots.append(dot)
        }
        place()   // the count changes the grid, and the dots move without sliding
        CATransaction.commit()
    }

    private func paint(_ dot: CALayer, _ pip: ChildrenBadge.Pip) {
        let color: NSColor =
            pip == .asks ? .systemOrange : pip == .failed ? .systemRed : pip == .browses ? lit : .secondaryLabelColor
        dot.backgroundColor = pip == .finished ? NSColor.clear.cgColor : color.cgColor
        dot.borderColor = color.cgColor
        dot.borderWidth = pip == .finished ? 1 : 0
        dot.shadowColor = color.cgColor
        dot.shadowOpacity = pip == .asks || pip == .browses ? 0.8 : 0
    }
}
