import AppKit
import Core
import DesignKit
import KelpKit

/// A side of a screen that the strip can hide behind, as a picture-in-picture video does in Dia. The strip never hides
/// behind the bottom (the Dock) or the top (the menu bar).
enum StripEdge: String, Codable { case left, right }

/// The geometry of a strip behind an edge, worked out without a window.
@MainActor
extension StripModel {
    /// How far a strip at rest behind an edge stands out of it: a thin tab with the glint on it. It is still easy to
    /// hit, because the pointer stops at the edge of the screen.
    static let sliver: CGFloat = 12
    /// How long the pointer rests on the tab before it opens, so brushing past the edge opens nothing.
    static let opensAfter: TimeInterval = 0.3
    /// How long a question's line stays out; a failure's line stays out for less time, since it waits for nothing.
    static let questionStays: TimeInterval = 6, failureStays: TimeInterval = 4, doneStays: TimeInterval = 3

    /// Returns the side to hide behind when the strip is let go more than a third past it.
    /// One already behind an edge (`from`) stays there, at its new height, unless it is dragged clear of it.
    static func edge(dropped frame: NSRect, in area: NSRect, from: StripEdge? = nil) -> StripEdge? {
        if from == .right, area.maxX - frame.maxX < StripButton.stripHeight { return .right }
        if from == .left, frame.minX - area.minX < StripButton.stripHeight { return .left }
        if frame.maxX - area.maxX > frame.width / 3 { return .right }
        if area.minX - frame.minX > frame.width / 3 { return .left }
        return nil
    }

    /// Whether a side of the screen is an outer edge. A side with another screen past it isn't, because a strip hidden
    /// there would show on that screen.
    static func outer(_ edge: StripEdge, of screen: NSRect, among others: [NSRect]) -> Bool {
        !others.contains { other in
            let beside =
                edge == .right
                ? other.minX >= screen.maxX - 1 && other.minX <= screen.maxX + 1
                : other.maxX <= screen.minX + 1 && other.maxX >= screen.minX - 1
            return beside && other.maxY > screen.minY && other.minY < screen.maxY
        }
    }

    /// Returns the frame of a strip behind `edge`, `size` of it out. It stands on the edge itself, a hairline past it,
    /// so its border isn't drawn there. `y` is measured up from the bottom of the area, and what is out grows up from
    /// it.
    static func tucked(_ size: NSSize, in area: NSRect, edge: StripEdge, y: CGFloat) -> NSRect {
        let width = size.width + Metrics.hairline
        let originX = edge == .right ? area.maxX - size.width : area.minX - Metrics.hairline
        let bottom = max(area.minY + margin, min(area.minY + y, area.maxY - size.height - margin))
        return NSRect(x: originX, y: bottom, width: width, height: size.height)
    }

    /// Returns the news that comes out of the edge as a line or flashes its tile. That is each item not told yet that
    /// is as loud as `upTo` (questions, failures or finished work, whatever brings the strip up, see `loudest`), with
    /// the oldest question first. Work going on is never news.
    static func news(_ items: [StripItem], told: Set<String>, upTo: DockFace.Cell = .failed) -> [StripItem] {
        items.filter { $0.cell != .working && $0.cell <= upTo && !told.contains(newsKey($0)) }.sorted {
            ($0.cell, $0.since) < ($1.cell, $1.since)
        }
    }

    /// Returns how long a line stays out. A question stays longest, a failure less, and finished work only a moment,
    /// because it waits for nothing.
    static func stays(_ cell: DockFace.Cell) -> TimeInterval {
        cell == .asks ? questionStays : cell == .failed ? failureStays : doneStays
    }

    static func newsKey(_ item: StripItem) -> String { "\(item.session)|\(item.since.timeIntervalSince1970)" }
}

/// The one mark on the tab of a strip behind an edge. It is a short bar in the state's colour that glows for a question
/// or a failure (and breathes for a question), a dot when something finished, and a still grey bar while the agents
/// work.
final class StripGlint: NSView {
    static let size = NSSize(width: 6, height: 14)
    private let mark = CALayer(), second = CALayer()

    var cell: DockFace.Cell? { didSet { if cell != oldValue { needsDisplay = true } } }
    /// Set when more than one workspace asks, so the glint shows two bars and a second question doesn't hide behind the
    /// first.
    var twice = false { didSet { if twice != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(mark)
        layer?.addSublayer(second)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height)
        ])
        followReduceMotion(#selector(motionChanged))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func motionChanged() { needsDisplay = true }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let size = Self.size, dot = cell == .done, two = twice && cell == .asks
        CATransaction.still {
            let bar: CGFloat = two ? 2 : size.width - 2
            mark.frame =
                dot
                ? CGRect(x: 0, y: (size.height - size.width) / 2, width: size.width, height: size.width)
                : CGRect(x: two ? 0 : 1, y: 0, width: bar, height: size.height)
            second.frame = CGRect(x: size.width - bar, y: 0, width: bar, height: size.height)
            second.isHidden = !two
            let color: NSColor =
                switch cell {
                case .asks: .needsYou
                case .failed: .systemRed
                case .done: .labelColor
                default: .secondaryLabelColor
                }
            let glows = cell == .asks || cell == .failed
            for layer in [mark, second] {
                layer.cornerRadius = dot ? size.width / 2 : bar / 2
                layer.backgroundColor = color.cgColor
                layer.shadowColor = color.cgColor
                layer.shadowRadius = glows ? 4 : 0
                layer.shadowOpacity = glows ? 0.9 : 0
                layer.shadowOffset = .zero
                layer.removeAllAnimations()
            }
        }
        // Only a question breathes, because it waits for the user, as a tab's glow does. Work going on is the quiet
        // state and stands still.
        guard cell == .asks, !Motion.reduced else { return }
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 1
        breathe.toValue = 0.35
        breathe.duration = Motion.breathe
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.beginTime = Motion.beat(2 * Motion.breathe)
        breathe.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)   // as the spinners
        for layer in [mark, second] { layer.add(breathe, forKey: "breathe") }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsDisplay = true
    }   // animations stop when a view leaves a window
}
