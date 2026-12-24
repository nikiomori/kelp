import AppKit
import Core
import DesignKit
import KelpKit

/// The strip behind a screen edge: one shape that grows out of it. At rest it is a thin tab with a mark on it. News
/// makes it a line, the pointer resting on it a card or a list, and it goes back by itself. This holds what it shows;
/// when it turns from one to another is the strip's to say (`AgentStrip+Side`).
@MainActor
final class StripSide {
    enum Face: Equatable {
        case tab
        /// One piece of news, and how many more questions wait behind it.
        case line(StripItem, more: Int)
        /// Who is at work, a row for each project.
        case list([StripItem])
        /// The card of the agent in this session.
        case card(String)
    }

    static let cardWidth: CGFloat = 352, listWidth: CGFloat = 330, inset: CGFloat = 14
    private static let tab = NSSize(width: StripModel.sliver, height: StripButton.stripHeight)

    let view = StripRow()
    private(set) lazy var ground = FloatingCard.ground(view, radius: Metrics.radiusLG)
    private let glint = StripGlint()
    private var glintSide: [NSLayoutConstraint] = []

    private(set) var face = Face.tab
    private(set) var page: NSView?
    /// How much of the strip is out of the edge.
    private(set) var size = StripSide.tab
    /// Where the strip was last sent, so a refresh in the middle of a move doesn't start the move again.
    var goal: NSRect?

    /// Whether the pointer (or a click) opened the strip. News waits its turn meanwhile.
    var opened = false
    /// News waiting to come out as a line, one after another.
    var pending: [StripItem] = []
    /// The questions answered here (`StripModel.key`), which their agents go on showing until they move on.
    var answered: Set<String> = []
    /// What was typed to an agent when its card went back, by session, for when it opens again.
    var drafts: [String: String] = [:]
    /// The projects over the open card.
    weak var heads: StripHeads?
    /// Waits to open or to go back as the pointer comes and leaves.
    var hovering: Timer?
    /// Ends the line.
    var lasting: Timer?

    init() {
        view.addSubview(glint)
        glint.centerYAnchor.constraint(equalTo: view.bottomAnchor, constant: -Self.tab.height / 2).isActive = true
    }

    /// Shows the loudest state on the tab, with two bars when more than one project asks.
    func mark(_ items: [StripItem]) {
        glint.cell = items.map(\.cell).min()
        glint.twice = items.count { $0.cell == .asks } > 1
        let first = items.min { $0.cell < $1.cell }
        view.setAccessibilityLabel(
            [first?.name, first.map { StripModel.status($0.cell).words }].compactMap { $0 }.joined(separator: ", "))
    }

    /// Turns the strip to `face`, whose content is `page`. The content stands still on the edge while the shape grows
    /// over it, fading in as what was there fades out.
    func show(_ face: Face, _ page: NSView?, at edge: StripEdge, animated: Bool) {
        self.face = face
        view.setAccessibilityElement(page == nil)   // open, what is in it is read instead
        view.setAccessibilityRole(page == nil ? .button : .group)
        stand(at: edge)
        if page !== self.page {
            self.page.map { leave($0, animated: animated) }
            self.page = page
            page.map { come($0, at: edge, animated: animated) }
        }
        page?.layoutSubtreeIfNeeded()
        size = page?.fittingSize ?? Self.tab
        let radius: CGFloat =
            switch face {
            case .tab: Metrics.radiusLG
            case .line: size.height / 2
            case .list, .card: Metrics.radiusXL + Metrics.gap
            }
        ground.layer?.animate("cornerRadius", to: radius, duration: animated ? Motion.fold : 0)
        glint.layer?.animate("opacity", to: Float(page == nil ? 1 : 0), duration: animated ? Motion.fast : 0)
    }

    /// The tab again at once, with nothing waiting, for a strip that just came up or moved.
    func reset(at edge: StripEdge) {
        hovering?.invalidate()
        lasting?.invalidate()
        (opened, pending, goal) = (false, [], nil)
        view.pointerOn = false
        show(.tab, nil, at: edge, animated: false)
    }

    /// Rounds the corners away from the edge only, and puts the mark on that side of the tab.
    private func stand(at edge: StripEdge) {
        ground.layer?.maskedCorners =
            edge == .left
            ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        NSLayoutConstraint.deactivate(glintSide)
        let inset = (Self.tab.width - StripGlint.size.width) / 2
        glintSide = [
            edge == .left
                ? glint.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset)
                : glint.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset)
        ]
        NSLayoutConstraint.activate(glintSide)
    }

    private func come(_ page: NSView, at edge: StripEdge, animated: Bool) {
        page.translatesAutoresizingMaskIntoConstraints = false
        page.wantsLayer = true
        view.addSubview(page)
        NSLayoutConstraint.activate([
            page.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            edge == .left
                ? page.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.hairline)
                : page.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.hairline)
        ])
        guard animated else { return }
        page.layer?.opacity = 0
        page.layer?.animate("opacity", to: Float(1), duration: Motion.appear)
    }

    private func leave(_ page: NSView, animated: Bool) {
        guard animated, !Motion.reduced else { return page.removeFromSuperview() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.fast
            page.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { page.removeFromSuperview() }   // AppKit runs it on the main thread
        }
    }
}
