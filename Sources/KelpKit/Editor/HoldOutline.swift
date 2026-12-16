// The edge of a page an agent has: a thin line round the pane's content, with a light running along it while the agent
// acts, in ink, and while it asks the user, in orange over a faint orange edge.
import AppKit
import DesignKit

/// Draws over a pane the edge of the page an agent has in its chosen tab (`TabStrip.Item.hold`). It takes no clicks.
@MainActor
final class HoldOutline: NSView {
    /// One lap of the light around the edge: three passes of the light over a working name, so it moves calmly.
    static let lap: TimeInterval = Motion.shimmer * 3
    /// How long the light is along the edge: as wide as the light over a working name.
    static let light: CGFloat = NSTextField.shimmerBand
    /// How far in from the content's edge the line runs: inside the pane, as a pane's glow does.
    nonisolated static let inset: CGFloat = 1
    /// How strong the orange edge is under the light while the agent asks.
    static let asksEdge: CGFloat = 0.45

    /// The shape to draw, worked out from the strip and the content when the edge is next drawn.
    struct Shape: Equatable {
        let path: CGPath, hold: PageHold
        static func == (a: Shape, b: Shape) -> Bool { a.hold == b.hold && a.path == b.path }

        init(edge: NSRect, hold: PageHold) {
            path = HoldOutline.edge(edge)
            self.hold = hold
        }
    }
    var shape: () -> Shape? = { nil }

    private let line = CAShapeLayer(), lights = CAShapeLayer()
    private var drawn: Shape?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for part in [line, lights] {
            part.fillColor = nil
            part.lineJoin = .round
            layer?.addSublayer(part)
        }
        line.lineWidth = Metrics.underline
        lights.lineWidth = Metrics.strokeBold
        lights.lineCap = .round
        lights.shadowOffset = .zero
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Draws the edge again once layout is done: the content has its frame by then.
    override func updateLayer() {
        let shape = shape(), asks = shape?.hold == .asks
        effectiveAppearance.performAsCurrentDrawingAppearance {
            line.strokeColor = (asks ? NSColor.systemOrange.withAlphaComponent(Self.asksEdge) : .systemGray).cgColor
            lights.strokeColor = (asks ? NSColor.systemOrange : .labelColor).cgColor
            // An ink light has a dark rim so it shows on a light page; an orange one glows a little.
            lights.shadowColor = (asks ? NSColor.systemOrange : .black).cgColor
        }
        lights.shadowOpacity = asks ? 0.9 : 0.75
        lights.shadowRadius = asks ? 3 : 1.5
        guard shape != drawn else { return }
        drawn = shape
        CATransaction.still {
            for part in [line, lights] { part.frame = bounds }
            line.path = shape?.path
            let running = shape.flatMap { $0.hold == .waiting ? nil : $0.path }
            lights.path = running
            run(running.map(Self.length))
        }
    }

    /// Sends the light round an edge `length` long, or takes it away. Under Reduce Motion it stands still at the top
    /// left, where the edge starts.
    private func run(_ length: CGFloat?) {
        guard let length, length > Self.light else {
            lights.removeAnimation(forKey: "lap")
            return lights.isHidden = true
        }
        lights.isHidden = false
        lights.lineDashPattern = [NSNumber(value: Double(Self.light)), NSNumber(value: Double(length - Self.light))]
        guard !Motion.reduced else { return lights.removeAnimation(forKey: "lap") }
        let lap = CABasicAnimation(keyPath: "lineDashPhase")
        lap.fromValue = 0
        lap.toValue = -length
        lap.duration = Self.lap
        lap.repeatCount = .infinity
        lights.add(lap, forKey: "lap")
    }

    /// The length of `path`, its curves taken as straight: near enough for the corners of an outline.
    static func length(_ path: CGPath) -> CGFloat {
        var total: CGFloat = 0, last = CGPoint.zero, start = CGPoint.zero
        path.applyWithBlock { element in
            let e = element.pointee, points = e.points
            let end: CGPoint? =
                switch e.type {
                case .moveToPoint: nil
                case .addLineToPoint: points[0]
                case .addQuadCurveToPoint: points[1]
                case .addCurveToPoint: points[2]
                case .closeSubpath: start
                @unknown default: nil
                }
            if let end { total += hypot(end.x - last.x, end.y - last.y) }
            if e.type == .moveToPoint { start = points[0] }
            last = e.type == .closeSubpath ? start : end ?? points[0]
        }
        return total
    }

    /// The edge of `content`, in a view whose y goes up: a rounded rectangle `inset` inside it, starting at the top
    /// left and running right, so a light standing still sits at the top left.
    nonisolated static func edge(_ content: NSRect, radius: CGFloat = Metrics.radiusSM) -> CGPath {
        let r = content.insetBy(dx: inset, dy: inset), path = CGMutablePath()
        path.move(to: CGPoint(x: r.minX + radius, y: r.maxY))
        path.addArc(
            tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: radius)
        path.closeSubpath()
        return path
    }
}
