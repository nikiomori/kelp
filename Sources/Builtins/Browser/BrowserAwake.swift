// While an agent works in a page, the page runs as a page on screen does, wherever it is: in a tab behind another, in
// a workspace off screen, or in a window another app covers. WebKit draws no frames for a page it thinks nobody sees
// (no requestAnimationFrame, CSS animations and transitions never end) and slows its timers, so a page that waits on
// them would stop halfway through what the agent did.
import AppKit
import WebKit

extension BrowserTab {
    /// How long after the agent's last action its page goes back to resting as hidden pages do. Tests shorten it.
    static var awakeFor: TimeInterval = 30

    /// Keeps the page running for an action that starts now. A page out of view goes into a window nobody sees.
    func wakeForAgent() {
        acting += 1
        resting.cancel()
        seesCover(false)
        if park == nil, web.window == nil || web.isHiddenOrHasHiddenAncestor { park = PagePark(web) }
    }

    /// The action ended. Once the agent has done nothing for `awakeFor`, the page rests.
    func agentDone() {
        acting -= 1
        noteSeen()
        guard acting == 0 else { return }
        resting.after(Self.awakeFor) { [weak self] in self?.rest() }
    }

    /// The page looks another way than when its picture was taken.
    func noteSeen() { if drive != nil { AgentPages.of(app).change(pageId) { $0.seen = Date() } } }

    /// The page goes back to being as awake as where it is.
    func rest() {
        guard acting == 0 else { return }
        leavePark()
        seesCover(true)
    }

    /// Called when the tab or the page may have come into view: a page held out of view goes back in its place.
    func backInView() {
        if park?.homeShown == true { leavePark() }
    }

    func leavePark() {
        guard let park else { return }
        park.end()
        self.park = nil
        placeWeb()
    }

    /// The view the page sits in within the tab, while it's held out of view too.
    var pageHolder: NSView? { park?.home ?? web.superview }

    /// Whether WebKit takes a page under another window, or another app's, as hidden.
    private func seesCover(_ on: Bool) {
        let setter = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard let method = web.method(for: setter) else { return }
        typealias Set = @convention(c) (NSObject, Selector, Bool) -> Void
        unsafeBitCast(method, to: Set.self)(web, setter, on)
    }
}

/// A see-through window that holds an agent's page while it is out of view, so WebKit runs the page as one on screen.
/// The window takes no clicks and never comes forward; it sits behind other windows on every Space, and stays out of
/// Mission Control, ⌘` and the Window menu.
/// Limit: when the user hides Kelp (⌘H) or minimizes its window, its pages rest as hidden ones do.
@MainActor
final class PagePark {
    /// Where the page goes back to.
    let home: NSView
    private let web: WKWebView
    private let window: NSPanel

    init?(_ web: WKWebView) {
        guard let home = web.superview else { return nil }
        (self.web, self.home) = (web, home)
        let size = web.frame.size
        window = NSPanel(
            contentRect: CGRect(origin: NSScreen.main?.visibleFrame.origin ?? .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.animationBehavior = .none
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        web.removeFromSuperview()
        web.translatesAutoresizingMaskIntoConstraints = true
        web.frame = CGRect(origin: .zero, size: size)
        window.contentView?.addSubview(web)
        window.orderBack(nil)
    }

    /// Whether the place the page came from is on screen again.
    var homeShown: Bool { home.window != nil && !home.isHiddenOrHasHiddenAncestor }

    func resize(_ size: CGSize) {
        window.setContentSize(size)
        web.frame = CGRect(origin: .zero, size: size)
    }

    /// Puts the page back where it was, under what covers it there. The tab lays it out again (`placeWeb`).
    func end() {
        window.orderOut(nil)
        web.removeFromSuperview()
        web.translatesAutoresizingMaskIntoConstraints = false
        home.addSubview(web, positioned: .below, relativeTo: nil)
    }
}
