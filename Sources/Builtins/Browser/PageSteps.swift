// Pages gone to, for the history. A site can also go from one of its pages to the next without loading it (a video, a
// folder of a repository, a mail): that is a page gone to as well.
import DesignKit
import Foundation
import KelpKit
import WebKit

/// The place in the tab's Back list that was noted last.
@MainActor
final class PageSteps {
    fileprivate var at: WKBackForwardListItem?
    fileprivate let clock = Debounce()
}

extension BrowserTab {
    /// Notes the page the tab is at, unless it's an agent's, a private one, or one of a space that locks.
    func remember() {
        asked.steps.clock.cancel()
        asked.steps.at = web.backForwardList.currentItem
        guard !agent, !isPrivate, home?.remembers(self) != false, let url = web.url?.withoutWords else { return }
        BrowserHistory.visited(url, title: web.title)
        SiteIcons.of(app).learn(from: self)
        keepState()
    }

    /// A page is there. One left before all of it came, or that never ends loading, was gone to as well; one that sends
    /// the user on at once wasn't, nor is the address that it goes to now.
    func noteSoon() {
        asked.steps.clock.after(1) { [weak self] in
            if let self, web.url == committed { remember() }
        }
    }

    /// The address changed. Once it stands for a second, the page has its own title, and one only passed isn't noted.
    func stepped() {
        guard asked.steps.at != nil else { return }   // still at its first load
        asked.steps.clock.after(1) { [weak self] in self?.noteStep() }
    }
    func noteStep() {
        let steps = asked.steps
        // A place that only got another address (a map that moved, a filter) is no page of its own.
        guard !web.isLoading, let last = steps.at, let now = web.backForwardList.currentItem, now !== last else {
            return
        }
        if Self.isPart(now.url, of: last.url) { return steps.at = now }
        remember()
    }

    /// Whether two addresses are of one page, at a part of it each. `#/` and `#!` begin the pages of older sites.
    nonisolated static func isPart(_ url: URL, of other: URL) -> Bool {
        func whole(_ url: URL) -> Substring { url.absoluteString.prefix { $0 != "#" } }
        let parts = [url, other].map { $0.fragment ?? "" }
        return whole(url) == whole(other) && !parts.contains { $0.hasPrefix("/") || $0.hasPrefix("!") }
    }
}
