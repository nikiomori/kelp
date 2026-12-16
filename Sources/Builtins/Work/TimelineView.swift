import AppKit
import Core
import DesignKit
import KelpKit

/// The Map's Timeline: a turn's lanes, one per agent, with each step a bar as long as it took (`TurnTimeline`).
/// Grey bars; a failed step outlined in red, a question to the user hatched orange. Dashed lines join a subagent's
/// lane where it was started and where it reported back. A line over the lanes says where the time went, the axis
/// under them how long it was. The pointer on a bar shows its card; a click opens what the step touched.
@MainActor
final class TimelineView: NSView {
    var timeline = TurnTimeline() { didSet { if timeline != oldValue { relayout() } } }
    var onHover: (TurnTimeline.Bar?, NSRect) -> Void = { _, _ in }
    var onActivate: (AgentWork.Step) -> Void = { _ in }

    private var hits: [(bar: TurnTimeline.Bar, rect: NSRect)] = []
    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var elements: [NSAccessibilityElement] = []
    private let caption = NSFont.uiDigits(TextSize.caption)
    private var pad: CGFloat { Metrics.pageInset }
    private var laneHeight: CGFloat { TextSize.of(Metrics.rowTwoLine) }
    private var barHeight: CGFloat { TextSize.of(Metrics.control) }
    private var summaryHeight: CGFloat { TextSize.of(Metrics.row) + Metrics.gapWide }
    private var axisHeight: CGFloat { TextSize.of(Metrics.row) }
    private var nameWidth: CGFloat {
        let widest = timeline.lanes.map {
            ($0 as NSString).size(withAttributes: [.font: NSFont.ui(TextSize.row)]).width
        }
        return (widest.max() ?? 0) + 2 * Metrics.blockGap
    }
    /// Points a second: the turn fills the room, however long it was.
    private var scale: CGFloat {
        max(0.01, (bounds.width - 2 * pad - nameWidth) / max(1, CGFloat(timeline.length)))
    }

    override var isFlipped: Bool { true }

    override func resize(withOldSuperviewSize oldSize: NSSize) { relayout() }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        relayout()
    }

    /// As wide as the room it is shown in (at least a card's width for the bars), as tall as its lanes.
    private func relayout() {
        let size = NSSize(
            width: max(superview?.bounds.width ?? frame.width, nameWidth + 2 * pad + Metrics.cardWidth),
            height: 2 * pad + summaryHeight + CGFloat(timeline.lanes.count) * laneHeight + axisHeight)
        if frame.size != size { setFrameSize(size) }
        hits = timeline.bars.map { ($0, rect($0)) }
        elements = hits.enumerated().compactMap { index, hit in element(index, hit.bar, hit.rect) }
        needsDisplay = true
    }

    private func x(_ seconds: TimeInterval) -> CGFloat { pad + nameWidth + CGFloat(seconds) * scale }
    private func laneTop(_ lane: Int) -> CGFloat { pad + summaryHeight + CGFloat(lane) * laneHeight }

    func rect(_ bar: TurnTimeline.Bar) -> NSRect {
        let left = x(bar.from)
        return NSRect(
            x: left, y: laneTop(bar.lane) + (laneHeight - barHeight) / 2,
            width: max(Metrics.markRadius * 2, x(bar.to) - left - Metrics.iconGap), height: barHeight)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let top = laneTop(0), bottom = laneTop(timeline.lanes.count)
        drawSummary()
        // Marks far enough apart for the longest one's words.
        let widest = NSAttributedString(string: TurnTimeline.span(timeline.length), attributes: [.font: caption])
        let ticks = TurnTimeline.ticks(
            length: timeline.length, width: x(timeline.length) - x(0),
            spacing: widest.size().width + 2 * Metrics.blockGap)
        for tick in ticks {
            NSColor.fillRest.setFill()
            NSRect(x: x(tick), y: top, width: Metrics.hairline, height: bottom - top).fill()
            let label = NSAttributedString(
                string: TurnTimeline.span(tick),
                attributes: [.font: caption, .foregroundColor: NSColor.secondaryLabelColor])
            label.draw(at: NSPoint(x: x(tick), y: bottom + Metrics.gapTight))
        }
        for (lane, name) in timeline.lanes.enumerated() {
            let words = NSAttributedString(
                string: name,
                attributes: [
                    .font: NSFont.ui(TextSize.row),
                    .foregroundColor: lane == 0 ? NSColor.labelColor : NSColor.secondaryLabelColor
                ])
            words.draw(at: NSPoint(x: pad, y: laneTop(lane) + (laneHeight - words.size().height) / 2))
        }
        // A link runs between the bars of its two lanes, not over their words.
        for link in timeline.links {
            let (upper, lower) = (min(link.from, link.to), max(link.from, link.to))
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(link.at), y: laneTop(upper) + (laneHeight + barHeight) / 2))
            path.line(to: NSPoint(x: x(link.at), y: laneTop(lower) + (laneHeight - barHeight) / 2))
            path.lineWidth = Metrics.hairline
            path.setLineDash(Metrics.dash.map { $0 * 2 }, count: Metrics.dash.count, phase: 0)
            NSColor.secondaryLabelColor.setStroke()
            path.stroke()
        }
        let longest = timeline.longest?.bar
        for (index, hit) in hits.enumerated() {
            draw(hit.bar, in: hit.rect, hovered: index == hovered, longest: hit.bar == longest)
        }
    }

    /// The summary in grey, where the time went in the label's colour.
    private func drawSummary() {
        let parts = timeline.summary
        let line = NSMutableAttributedString(
            string: parts.lead, attributes: [.font: caption, .foregroundColor: NSColor.secondaryLabelColor])
        if let longest = parts.longest {
            line.append(
                NSAttributedString(
                    string: " " + longest, attributes: [.font: caption, .foregroundColor: NSColor.labelColor]))
        }
        line.draw(at: NSPoint(x: pad, y: pad))
    }

    private func draw(_ bar: TurnTimeline.Bar, in rect: NSRect, hovered: Bool, longest: Bool) {
        let plate = NSBezierPath(roundedRect: rect, xRadius: Metrics.radiusXS, yRadius: Metrics.radiusXS)
        var ink = NSColor.labelColor
        switch bar.look {
        case .step:
            (hovered ? NSColor.fillPressed : .fillSelected).setFill()
            plate.fill()
        case .writes:
            (hovered ? NSColor.fillHover : .fillRest).setFill()
            plate.fill()
            ink = .secondaryLabelColor
        case .failed:
            (hovered ? NSColor.fillHover : .fillRest).setFill()
            plate.fill()
            stroke(plate, NSColor.textRed)
            ink = .textRed
        case .asks:
            hatch(rect, plate)
            stroke(plate, NSColor.systemOrange)
            ink = .textOrange
        }
        let label = bar.look == .failed ? "✕ " + bar.label : bar.label
        let room = rect.insetBy(dx: Metrics.gap, dy: 0)
        guard room.width > Metrics.iconSmall else { return }
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: caption, .foregroundColor: ink, .paragraphStyle: cut]
        var words = NSAttributedString(string: label, attributes: attributes)
        if longest {
            let long = NSAttributedString(
                string: label + " · " + TurnTimeline.span(bar.length), attributes: attributes)
            if long.size().width <= room.width { words = long }
        }
        // A bar too short for a few letters stays without words, rather than a lone "…".
        let least = NSAttributedString(string: String(label.prefix(3)) + "…", attributes: attributes).size().width
        guard words.size().width <= room.width || least <= room.width else { return }
        let height = words.size().height
        words.draw(
            with: NSRect(x: room.minX, y: rect.midY - height / 2, width: room.width, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func stroke(_ plate: NSBezierPath, _ color: NSColor) {
        color.setStroke()
        plate.lineWidth = Metrics.hairline
        plate.stroke()
    }

    /// Diagonal hatching in the waiting colour (status-waiting), as a question's wait is drawn in Agents Overview.
    private func hatch(_ rect: NSRect, _ plate: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        plate.addClip()
        NSColor.fillTint(.systemOrange).setStroke()
        let lines = NSBezierPath()
        lines.lineWidth = Metrics.hairline * 3
        var at = rect.minX - rect.height
        while at < rect.maxX {
            lines.move(to: NSPoint(x: at, y: rect.maxY))
            lines.line(to: NSPoint(x: at + rect.height, y: rect.minY))
            at += Metrics.gapWide
        }
        lines.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
    }

    /// The bar under a point; what the agent wrote between steps has no card.
    private func bar(at point: NSPoint) -> Int? {
        hits.lastIndex { $0.bar.step != nil && $0.rect.insetBy(dx: 0, dy: -Metrics.gapTight).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        let index = bar(at: convert(event.locationInWindow, from: nil))
        guard index != hovered else { return }
        hovered = index
        onHover(index.map { hits[$0].bar }, index.map { hits[$0].rect } ?? .zero)
    }
    override func mouseExited(with event: NSEvent) {
        hovered = nil
        onHover(nil, .zero)
    }
    override func mouseDown(with event: NSEvent) {
        guard let index = bar(at: convert(event.locationInWindow, from: nil)), let step = hits[index].bar.step
        else { return }
        onActivate(step)
    }

    // MARK: VoiceOver

    private func element(_ index: Int, _ bar: TurnTimeline.Bar, _ rect: NSRect) -> NSAccessibilityElement? {
        guard bar.step != nil else { return nil }
        let element = NSAccessibilityElement()
        element.setAccessibilityRole(.button)
        let name = timeline.lanes.indices.contains(bar.lane) ? timeline.lanes[bar.lane] : ""
        element.setAccessibilityLabel(
            [name, bar.look == .failed ? String(localized: "Failed") : nil, bar.label, TurnTimeline.span(bar.length)]
                .compactMap { $0 }.joined(separator: ", "))
        element.setAccessibilityFrameInParentSpace(rect)
        element.setAccessibilityParent(self)
        return element
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? {
        [timeline.summary.lead, timeline.summary.longest].compactMap { $0 }.joined(separator: " ")
    }
    override func accessibilityChildren() -> [Any]? { elements }
}
