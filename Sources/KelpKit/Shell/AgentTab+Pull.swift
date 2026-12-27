// Two fingers pull the user's agent out of the page's edge: far enough, letting go shows its chat.
import AppKit
import DesignKit

extension AgentTab {
    /// How far the fingers have it out over the page. `label`: how much of the chat's name shows.
    struct Pull: Equatable {
        /// The fingers' way after which letting go shows the chat: about twice that of a swipe back.
        static let enough: CGFloat = 320
        /// Back under this it no longer would, so a finger that trembles at the end doesn't switch it.
        static let less: CGFloat = 290
        /// The most it comes out, but for the name, and how tall it gets beside what it is at rest.
        private static let reach: CGFloat = 100, tall: CGFloat = 0.6

        var out = AgentTab.rest.width, k: CGFloat = 1, label: CGFloat = 0

        /// It goes slower than the fingers, and slower the further out it is.
        init(_ travel: CGFloat = 0, name: CGFloat? = nil) {
            let part = 1 - exp(-max(travel, 0) / 200)
            out += Self.reach * part
            k += Self.tall * min(part / 0.65, 1)
            guard let name else { return }
            out = max(out, Metrics.appIcon + Metrics.gapWide + name + AgentTab.inset * 3)
            label = 1
        }
        /// How much its end is rounded by that.
        var drawn: CGFloat { min((k - 1) / 0.5, 1) }
        var size: CGSize { CGSize(width: out, height: AgentTab.rest.height * k) }

        /// Part of the way to another.
        func toward(_ next: Pull, by part: CGFloat) -> Pull {
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(b - a) < 0.01 ? b : a + (b - a) * part }
            var made = self
            (made.out, made.k, made.label) = (mix(out, next.out), mix(k, next.k), mix(label, next.label))
            return made
        }
        func isNear(_ next: Pull) -> Bool {
            abs(out - next.out) < 0.3 && abs(k - next.k) < 0.01 && abs(label - next.label) < 0.02
        }
    }

    /// The fingers went so far to the right since they came down.
    func pull(by travel: CGFloat) {
        guard agent != nil else { return }
        if !isPulled { card.close() }
        isPulled = true
        let was = isReady
        isReady = travel >= (was ? Pull.less : Pull.enough)
        if isReady, !hasTapped {
            hasTapped = true
            haptics.perform(.levelChange, performanceTime: .now)
        }
        if isReady != was { say() }
        go(to: Pull(travel, name: isReady ? nameWidth : nil))
    }
    /// The fingers let go: far enough out, its chat shows, or else it springs back.
    func letGo() {
        guard isPulled else { return }
        let goes = isReady
        (isPulled, isReady, hasTapped) = (false, false, false)
        go(to: Pull())
        guard goes, let agent else { return }
        app.workbench.focus(session: agent.id)
    }
    private func say() {
        guard isReady, let agent, let window else { return }
        let words = String(localized: "Back to \(app.catalog.displayName(agent))")
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// It follows a little behind, so that the fingers' steps, the name coming in and the way back are one movement.
    private func go(to next: Pull) {
        aim = next
        guard aim != shown else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || window?.isVisible != true { return land() }
        guard ticks == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        (ticks, ticked) = (link, link.timestamp)
    }
    @objc private func tick(_ link: CADisplayLink) {
        let passed = min(max(link.targetTimestamp - ticked, 0), 0.05)
        ticked = link.targetTimestamp
        shown = shown.toward(aim, by: 1 - exp(-passed / (isPulled ? 0.03 : 0.05)))
        if shown.isNear(aim) { land() }
    }
    /// It is where it goes to.
    func land() {
        ticks?.invalidate()
        ticks = nil
        shown = aim
    }
}

extension Workbench {
    /// Whether a page alone in the main window hides the user's agent, whose tab stands at its edge.
    package var canGoToAgent: Bool { agentAtEdge != nil }
    /// Two fingers pull that tab out by so much. nil: they let go.
    package func pullAgent(by travel: CGFloat?) {
        guard let tab = window?.agentTab else { return }
        if let travel { tab.pull(by: travel) } else { tab.letGo() }
    }
    /// Goes back to it from the start of a page's tab.
    package func goToAgent() { if let agentAtEdge { focus(session: agentAtEdge.id) } }
}
