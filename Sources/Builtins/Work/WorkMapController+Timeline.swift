import AppKit
import Core
import DesignKit
import KelpKit

// The Map tab's second view: the turn's steps in time (`TimelineView`), chosen in the bar beside the zoom.
extension WorkMapController {
    /// A drawing in a scroll view that zooms, on the text's ground: the tree, or the Timeline.
    @discardableResult
    static func zooming(_ drawing: NSView, in scroll: NSScrollView = NSScrollView()) -> NSScrollView {
        scroll.documentView = drawing
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = Metrics.zoom.lowerBound
        scroll.maxMagnification = Metrics.zoom.upperBound
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        return scroll
    }

    @objc func switchView() {
        inTime = views.selectedSegment == 1
        card.close()
        render()
    }

    /// Shows the turn on the Timeline, laid over the tree's place the first time it is chosen.
    func showTimeline(_ work: AgentWork) {
        let drawing = timeline ?? makeTimeline()
        let shown = drawing.enclosingScrollView
        scroll.isHidden = true
        if work.steps.isEmpty {
            empty.show(
                String(localized: "No Steps Yet"), symbol: "map",
                text: String(localized: "The turn’s steps show up here as the agent works."))
            shown?.isHidden = true
            return
        }
        empty.show(nil)
        shown?.isHidden = false
        agents.show(AgentPicker.entries(work, names: model.agentNames), picked: model.picked)
        now.stringValue = WorkSummary.now(work, working: work.now != nil, names: model.agentNames) ?? ""
        drawing.timeline = TurnTimeline.make(
            Self.picked(work, agents: model.agents), names: model.agentNames, now: Date(), working: work.now != nil)
    }

    private func makeTimeline() -> TimelineView {
        let drawing = TimelineView()
        drawing.onHover = { [weak self] bar, rect in self?.hover(bar, rect) }
        drawing.onActivate = { [weak self] in self?.model.open(step: $0) }
        let shown = Self.zooming(drawing)
        shown.hasHorizontalScroller = false
        shown.translatesAutoresizingMaskIntoConstraints = false
        scroll.superview?.addSubview(shown)
        NSLayoutConstraint.activate([
            shown.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            shown.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            shown.topAnchor.constraint(equalTo: scroll.topAnchor),
            shown.bottomAnchor.constraint(equalTo: scroll.bottomAnchor)
        ])
        timeline = drawing
        return drawing
    }

    /// Only the chosen agents' steps, as Steps lists them.
    static func picked(_ work: AgentWork, agents: Set<Int>?) -> AgentWork {
        guard let agents else { return work }
        var work = work
        work.steps = work.steps.filter { agents.contains($0.agent) }
        return work
    }

    func hover(_ bar: TurnTimeline.Bar?, _ rect: NSRect) {
        guard let bar, bar.step != nil else { return card.closeSoon() }
        card.open { [weak self] in
            guard let self else { return }
            guard let timeline else { return }
            card.show(StepCard(bar), relativeTo: rect, of: timeline, edge: .maxY)
        }
    }
}
