// The outline around a page an agent has: its tab and the pane under it as one shape, so the tab, the page's bar and
// the page read as the agent's. A light runs along it while the agent acts; it is orange while the agent waits for an
// answer.
import AppKit
import DesignKit

/// Draws over a pane the outline of the tabs whose page an agent has (`TabStrip.Item.hold`). The chosen tab's outline
/// goes on around the pane's content; a tab behind another has its own. It takes no clicks.
@MainActor
final class HoldOutline: NSView {
    /// One lap of the light around the outline: three passes of the light over a working name, so it moves calmly.
    static let lap: TimeInterval = Motion.shimmer * 3
    /// How long the light is along the outline: as wide as the light over a working name.
    static let light: CGFloat = NSTextField.shimmerBand

    /// The shapes to draw, worked out from the strip and the content when the outline is next drawn.
    struct Shape: Equatable {
        let path: CGPath, hold: PageHold
        static func == (a: Shape, b: Shape) -> Bool { a.hold == b.hold && a.path == b.path }
    }
    var shapes: () -> [Shape] = { [] }

    private let quiet = CAShapeLayer(), asks = CAShapeLayer(), lights = CAShapeLayer()
    private var drawn: [Shape] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for part in [quiet, asks, lights] {
            part.fillColor = nil
            part.lineJoin = .round
            layer?.addSublayer(part)
        }
        quiet.lineWidth = Metrics.underline
        asks.lineWidth = Metrics.strokeBold
        asks.shadowOpacity = 0.9
        asks.shadowRadius = 4
        asks.shadowOffset = .zero
        lights.lineWidth = Metrics.strokeBold
        lights.lineCap = .round
        lights.shadowOpacity = 0.75
        lights.shadowRadius = 1.5
        lights.shadowOffset = .zero
        lights.shadowColor = NSColor.black.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Draws the outline again once layout is done: the tabs and the content have their frames by then.
    override func updateLayer() {
        let shapes = shapes()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            quiet.strokeColor = NSColor.systemGray.cgColor
            asks.strokeColor = NSColor.systemOrange.cgColor
            asks.shadowColor = NSColor.systemOrange.cgColor
            lights.strokeColor = NSColor.labelColor.cgColor
        }
        guard shapes != drawn else { return }
        drawn = shapes
        CATransaction.still {
            for part in [quiet, asks, lights] { part.frame = bounds }
            quiet.path = Self.joined(shapes.filter { $0.hold != .asks })
            asks.path = Self.joined(shapes.filter { $0.hold == .asks })
            let acting = shapes.first { $0.hold == .acting }
            lights.path = acting?.path
            run(acting.map { Self.length($0.path) })
        }
    }

    /// Sends the light round an outline `length` long, or takes it away. Under Reduce Motion it stands still.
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

    private static func joined(_ shapes: [Shape]) -> CGPath? {
        guard !shapes.isEmpty else { return nil }
        let path = CGMutablePath()
        for shape in shapes { path.addPath(shape.path) }
        return path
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

    /// The outline of a tab `tab` over content `content`, in a view whose y goes up: up round the tab, then round the
    /// content, so the light goes from one into the other. Without content it is the tab's alone.
    static func outline(tab: NSRect, content: NSRect?, radius: CGFloat = Metrics.radiusSM) -> CGPath {
        let path = CGMutablePath(), w = Metrics.strokeBold / 2   // half the widest line: it stays inside
        let tab = tab.insetBy(dx: w, dy: w)
        guard let content = content?.insetBy(dx: w, dy: w) else {
            path.addRoundedRect(in: tab, cornerWidth: radius, cornerHeight: radius)
            return path
        }
        let top = content.maxY
        path.move(to: CGPoint(x: tab.minX, y: top))
        path.addArc(
            tangent1End: CGPoint(x: tab.minX, y: tab.maxY), tangent2End: CGPoint(x: tab.maxX, y: tab.maxY),
            radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: tab.maxX, y: tab.maxY), tangent2End: CGPoint(x: tab.maxX, y: top), radius: radius)
        path.addLine(to: CGPoint(x: tab.maxX, y: top))
        path.addArc(
            tangent1End: CGPoint(x: content.maxX, y: top), tangent2End: CGPoint(x: content.maxX, y: content.minY),
            radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: content.maxX, y: content.minY),
            tangent2End: CGPoint(x: content.minX, y: content.minY),
            radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: content.minX, y: content.minY), tangent2End: CGPoint(x: content.minX, y: top),
            radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: content.minX, y: top), tangent2End: CGPoint(x: tab.minX, y: top), radius: radius)
        path.closeSubpath()
        return path
    }
}
