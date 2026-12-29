// Two fingers that go back a page lead to the user's agent instead once they rest on the way: held still for half a
// second they fill the sign at the page's edge, and letting go goes there. The swipe is WebKit's own. It hears then
// that the fingers' gesture was cancelled, so the page comes back to its place.
import AppKit
import DesignKit
import KelpKit
import WebKit

@MainActor
final class PageRest {
    /// How far they pull the page before a rest counts, how much a resting finger trembles, and how much it slips as
    /// it lifts from a full sign.
    private static let least: CGFloat = 60, tremble: CGFloat = 8, slip: CGFloat = 30

    /// How far they went, and how far they were when they came to rest.
    private(set) var travel: CGFloat = 0
    private var still: CGFloat = 0
    /// How long they rest, and until when that is counted.
    private var rested: TimeInterval = 0
    private(set) var counted: TimeInterval = 0
    /// Whether the sign is full, and once they let go, whether it was.
    private(set) var isFull = false
    private var goes: Bool?
    private var frames: CADisplayLink?   // it keeps this, until `end`
    private weak var app: AppModel?
    var isOn: Bool { app != nil }

    /// WebKit began to follow a swipe over a page in `window`.
    func begin(in app: AppModel, _ window: NSWindow?, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        end()
        (self.app, travel, still, rested, counted, isFull, goes) = (app, 0, 0, 0, now, false, nil)
        app.workbench.onFingers = { [weak self] in self?.hear($0) ?? $0 }
        frames = window?.displayLink(target: self, selector: #selector(frame))
        frames?.add(to: .main, forMode: .common)
    }
    @objc private func frame() { fill() }
    /// How much of the sign's ring is full: none while the page is near its place or still moves.
    var share: CGFloat { travel < Self.least ? 0 : min(max((rested - Motion.fast) / Motion.hold, 0), 1) }

    func fill(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let app, goes == nil else { return }
        // In small steps: after a moment when the app was busy, the fingers' moves are still to be heard.
        rested += min(max(now - counted, 0), Motion.stagger)
        counted = now
        isFull = app.workbench.fillAgent(share)
    }

    /// Every event of two fingers, on its way to AppKit.
    func hear(_ event: NSEvent) -> NSEvent {
        guard isOn else { return event }
        if event.type == .scrollWheel, event.momentumPhase == [] {
            if event.phase == .began { end() }   // the next swipe
            if event.phase == .changed, goes == nil { move(by: event.scrollingDeltaX) }
        }
        guard event.isFingersEnd else { return event }
        letGo()
        return goes == true ? .fingersCancelled(as: event) ?? event : event
    }
    private func move(by dx: CGFloat) {
        travel += dx
        guard abs(travel - still) > (isFull ? Self.slip : Self.tremble) || travel < Self.least else { return }
        (still, rested) = (travel, 0)
        if isFull { fill() }
    }
    /// The trackpad tells the end twice, in either order, and the first that AppKit hears counts.
    private func letGo() {
        guard goes == nil else { return }
        goes = isFull
        stop()
        // AppKit may be asking for this event right now: the window changes once it has it.
        Task { [app] in app?.workbench.pullAgent(by: nil) }
    }
    private func stop() {
        frames?.invalidate()
        frames = nil
    }
    /// WebKit is done with the swipe, or another one starts.
    func end() {
        guard let app else { return }
        self.app = nil
        app.workbench.onFingers = nil
        stop()
        guard goes == nil else { return }
        _ = app.workbench.fillAgent(0)
        app.workbench.pullAgent(by: nil)
    }
}

extension NSEvent {
    // Limit: what the trackpad tells beside each move of two fingers has no public names. Where these change, nothing
    // is taken for the end, and the swipe goes back a page as ever.
    private static let kind = CGEventField(rawValue: 110), state = CGEventField(rawValue: 132)
    private static let scrolls: Int64 = 6, ended: Int64 = 4, cancelled: Int64 = 8

    /// Whether two fingers left the trackpad, as a view hears it or as AppKit's own swipe does.
    var isFingersEnd: Bool {
        if type == .scrollWheel { return momentumPhase == [] && phase == .ended }
        guard type == .gesture, let kind = Self.kind, let state = Self.state, let cgEvent else { return false }
        return cgEvent.getIntegerValueField(kind) == Self.scrolls
            && cgEvent.getIntegerValueField(state) == Self.ended
    }
    /// What the trackpad tells when two fingers' gesture is called off.
    static func fingersCancelled(as event: NSEvent) -> NSEvent? {
        guard let kind, let state, let made = CGEvent(source: nil), let was = event.cgEvent,
            let gesture = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue))
        else { return nil }
        made.type = gesture
        made.setIntegerValueField(kind, value: scrolls)
        made.setIntegerValueField(state, value: cancelled)
        (made.timestamp, made.location) = (was.timestamp, was.location)
        return NSEvent(cgEvent: made)
    }
}

extension BrowserTab {
    /// WebKit's words about its swipe between pages.
    @objc(_webViewDidBeginNavigationGesture:)
    func webViewDidBeginSwipe(_ web: WKWebView) {
        if isByAgent { pull.rest.begin(in: app, web.window) }
    }
    @objc(_webViewDidEndNavigationGesture:withNavigationToBackForwardListItem:)
    func webView(_ web: WKWebView, didEndSwipeTo item: WKBackForwardListItem?) { pull.rest.end() }
}
