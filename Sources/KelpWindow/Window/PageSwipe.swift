// The way back from a chat, or from Agents Overview, to the page the user was on: two fingers to the left over it,
// while the chats have the window to themselves.
import AppKit
import DesignKit
@_spi(Window) import KelpKit
import WebKit
import WorkbenchKit

@MainActor
final class PageSwipe {
    let sign = PullSign(.right)
    private weak var main: MainWindowController?
    /// How far the fingers went, while they pull the sign.
    private(set) var travel: CGFloat?
    private var watch: Any?

    init(_ main: MainWindowController) {
        self.main = main
        sign.go = { [app = main.app] in app.workbench.showWeb() }
        watch = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // AppKit calls local monitors on the main thread.
            MainActor.assumeIsolated {
                guard let self, event.window === self.main?.window else { return false }
                return self.holds(event, at: event.locationInWindow)
            } ? nil : event
        }
    }
    isolated deinit { watch.map(NSEvent.removeMonitor) }

    /// Whether a scroll is part of the swipe, which the chat doesn't get. Its scroll view would take the rest of a
    /// gesture from the first event it gets, so it doesn't hear the fingers come to rest either (as with
    /// `SidebarScrollView.holds`).
    func holds(_ event: NSEvent, at place: NSPoint) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase == [] else { return false }
        if let travel {
            guard event.phase != .ended, event.phase != .cancelled else {
                self.travel = nil
                sign.letGo()
                return true
            }
            pull(to: travel - event.scrollingDeltaX)
            return true
        }
        let dx = event.scrollingDeltaX, isBegun = event.phase == .began
        guard event.phase == .mayBegin || isBegun && dx < 0 && -dx > abs(event.scrollingDeltaY),
            NSEvent.isSwipeTrackingFromScrollEventsEnabled, isFree(at: place),
            let page = main?.app.workbench.pageToCome
        else { return false }
        if isBegun {
            sign.show(page.icon, page.name)
            pull(to: -dx)
        }
        return true
    }
    private func pull(to next: CGFloat) {
        travel = max(next, 0)
        sign.pull(by: max(next, 0))
    }

    /// Whether a chat or a screen of its own is there and nothing in it that scrolls sideways itself: wide code, a
    /// table, a web page.
    private func isFree(at point: NSPoint) -> Bool {
        guard let main, main.halves.sight == .chats,
            let hit = main.window?.contentView?.superview?.hitTest(point)
        else { return false }
        if let page = main.editors.page {
            return main.app.extensions.ownScreen(page.uri) != nil && hit.isDescendant(of: page.view)
                && !Self.scrollsSideways(page.view, at: point)
        }
        guard let area = main.editors.current,
            let pane = area.groupViews.values.first(where: { hit.isDescendant(of: $0.container) }),
            let tab = area.layout.groups[pane.groupId]?.selectedTab, TabURI.scheme(tab.uri) == "session"
        else { return false }
        return !Self.scrollsSideways(pane.container, at: point)
    }
    private static func scrollsSideways(_ view: NSView, at point: NSPoint) -> Bool {
        // What is in sight of a view that doesn't clip can reach past the view itself.
        let place = view.convert(point, from: nil)
        guard !view.isHidden, view.bounds.contains(place), view.visibleRect.contains(place) else { return false }
        if view is WKWebView { return true }
        if let scroll = view as? NSScrollView, let content = scroll.documentView,
            content.frame.width > scroll.contentView.bounds.width + 1
        {
            return true
        }
        return view.subviews.contains { scrollsSideways($0, at: point) }
    }
}

extension Workbench {
    /// The page that comes in sight in place of the chats: that of the chat in use, or the user's own tab. nil while
    /// none is open.
    var pageToCome: (name: String, icon: NSImage)? {
        guard sight == .chats, let place = makePlace() else { return nil }
        if following.isOn, let workspace = following.workspace, !inOwnWindow(workspace),
            let page = pageOfChat(in: workspace)
        {
            return (
                SidebarCell.pageTitle(page.id, on: workspace, app), pageLooks[page.id]?.icon ?? .symbol("safari")
            )
        }
        return place.sites(1).first.map { ($0.name, $0.icon) }
    }
}
