// The way from the start of a page's tab to the user's agent: two fingers to the right, and Back. Going back a page
// always comes first (PageRest.swift leads on from there), and people do it several times quickly, so neither counts
// before the user rested on that page.
import AppKit
import DesignKit
import KelpKit
import WebKit

@MainActor
final class PagePull {
    /// When the user came to the tab's first page, or their fingers last left the trackpad there.
    private(set) var since = ProcessInfo.processInfo.systemUptime
    /// How far the fingers went, while they pull the agent's tab.
    private(set) var travel: CGFloat?
    /// Whether there was a page to go back to.
    var couldGoBack = false
    /// Where there is, two fingers may rest on the way back.
    let rest = PageRest()
    private var watch: Any?
    private weak var app: AppModel?

    /// Closed while the fingers pull, the page leaves the agent's tab as it was.
    isolated deinit {
        rest.end()
        if travel != nil {
            app?.workbench.pullAgent(by: 0)
            app?.workbench.pullAgent(by: nil)
        }
        stop()
    }

    func arrive(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) { since = now }
    func hasRested(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool { now - since >= Motion.hold }

    /// Two fingers moved sideways over the page, which had no use for it.
    func heard(_ event: NSEvent, in app: AppModel) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase == [], event.phase != [] else { return }
        if event.phase == .began {
            let dx = event.scrollingDeltaX, isBack = dx > 0 && dx > abs(event.scrollingDeltaY)
            guard isBack, hasRested(at: event.timestamp) else { return since = max(since, event.timestamp) }
            (travel, self.app) = (0, app)
            follow(app)
        }
        since = max(since, event.timestamp)
        move(event, in: app)
    }
    private func follow(_ app: AppModel) {
        guard watch == nil else { return }
        watch = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // AppKit calls local monitors on the main thread.
            MainActor.assumeIsolated { self?.takes(event, in: app) == true } ? nil : event
        }
    }
    /// The rest of the gesture doesn't reach the page, which stays still. It hears how the gesture ends, as it heard
    /// it start.
    func takes(_ event: NSEvent, in app: AppModel) -> Bool {
        guard travel != nil, event.momentumPhase == [] else { return false }
        move(event, in: app)
        return travel != nil
    }
    private func move(_ event: NSEvent, in app: AppModel) {
        guard let now = travel else { return }
        since = max(since, event.timestamp)
        guard event.phase != .ended, event.phase != .cancelled else {
            stop()
            return app.workbench.pullAgent(by: nil)
        }
        let next = max(now + event.scrollingDeltaX, 0)
        travel = next
        app.workbench.pullAgent(by: next)
    }
    private func stop() {
        travel = nil
        watch.map(NSEvent.removeMonitor)
        watch = nil
    }
}

extension BrowserPlace {
    /// Back may lead on from the pages in sight once the agent's tab stands at their edge.
    func followStarts() {
        track(owner: self, now: false) { [app] in
            app.workbench.canGoToAgent
        } changed: { [weak self] _ in
            self?.pages.pages.forEach { $0.showButtons() }
        }
    }
}

extension BrowserTab {
    /// Whether it stands in the window with the agent's tab at its edge.
    var isByAgent: Bool {
        app.workbench.canGoToAgent
            && BrowserPlace.current(app)?.pages.pages.contains { $0 === (host ?? self) } == true
    }
    /// Whether two fingers lead straight to the user's agent: there is no page to swipe back to.
    var pullsAgent: Bool { !canGoBack && isByAgent }
    /// Whether Back does too: no other page opened this one.
    var leadsToAgent: Bool { pullsAgent && home?.opener(of: self) == nil }

    /// Follows whether there is a page to go back to.
    func followStart() {
        if pull.couldGoBack != canGoBack {
            pull.couldGoBack = canGoBack
            if !canGoBack { pull.arrive() }
        }
        // On macOS 27.0 WebKit keeps a swipe to itself while it may go back or on by one, so where there is neither it
        // may not. Limit: with a page to go on to, two fingers lead to the agent only on a newer macOS (27.2 does).
        let mayGo = !pullsAgent || web.canGoForward
        if web.allowsBackForwardNavigationGestures != mayGo { web.allowsBackForwardNavigationGestures = mayGo }
        // WebKit tells about a swipe only where the page doesn't bounce by itself: at the left, while it leads here.
        // Limit: the switch isn't public. Without it Back and the agent's tab are the ways.
        guard web.responds(to: Selector(("_setRubberBandingEnabled:"))) else { return }
        let all = Edge.all.rawValue, edges = pullsAgent ? all & ~Edge.left.rawValue : all
        if web.value(forKey: "rubberBandingEnabled") as? UInt != edges {
            web.setValue(edges, forKey: "rubberBandingEnabled")
        }
    }
    /// WebKit's `_WKRectEdge`.
    private struct Edge: OptionSet {
        let rawValue: UInt
        static let left = Edge(rawValue: 1), all = Edge(rawValue: 15)
    }

    /// WebKit's word that the page had no use for a scroll.
    @objc(_webView:didNotHandleWheelEvent:)
    func webView(_ web: WKWebView, didNotHandleWheelEvent event: NSEvent) {
        guard pull.travel != nil || pullsAgent, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return }
        pull.heard(event, in: app)
    }
}
