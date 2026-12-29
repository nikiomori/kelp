// Where a link the user clicked in one of their pages goes: a tab of its own, beside the page, over it, or its site's
// own space.
import AppKit
import Core
import KelpKit
import WebKit

extension BrowserPlace {
    /// Opens a link in a tab of its own: one clicked with ⌘ or the middle button, behind this one (⇧ brings it in
    /// front), one clicked with ⌥ beside it. One clicked with ⇧, and one to another site from a tab that stays, shows
    /// over the page.
    func takes(_ action: WKNavigationAction, from tab: BrowserTab) -> Bool {
        guard let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased()),
            action.navigationType == .linkActivated
        else { return false }
        // A page's script and an agent click too: they don't open tabs, nor take the user to another space.
        guard action.isUsers, !tab.agentAnswers else { return false }
        let isAlone = small(of: tab) != nil
        if action.modifierFlags.contains(.option), !isAlone {
            openBeside(url.absoluteString, from: tab)
            return true
        }
        let behind = action.modifierFlags.contains(.command) || action.buttonNumber == 4   // WebKit's middle button
        let shift = action.modifierFlags.contains(.shift)
        if !behind {
            if !shift, !action.isRedirect, action.targetFrame?.isMainFrame != false,
                ruled(url.absoluteString, tab) != nil
            {
                follow(url.absoluteString, from: tab)
                return true
            }
            let leaves = tabs[id(of: tab)]?.stays == true && Self.leaves(tab.uri, for: url)
            if isAlone, shift { follow(url.absoluteString, from: tab) }
            guard !isAlone, tab !== glance?.page, shift || leaves && action.targetFrame?.isMainFrame == true else {
                return isAlone && shift
            }
            look(at: url.absoluteString)
            return true
        }
        follow(url.absoluteString, from: tab, inFront: shift)
        return true
    }

    /// Shows the tab that a page opened before, as the user clicks a link to it again (`target=help`). WebKit loads it
    /// there without asking for its window to come in front, so nothing seemed to happen. Not for an agent's click, nor
    /// for a site that sends the window on later.
    func comesToFront(_ tab: BrowserTab, for action: WKNavigationAction) {
        // WebKit gives no frame for a load of Kelp's own.
        guard tab.openedByPage, tab.web.url != nil, !action.isRedirect,
            let from = (action.value(forKey: "sourceFrame") as? WKFrameInfo)?.webView, from !== tab.web,
            pages.pages.contains(where: { $0.web === from && !$0.agentAnswers }), let id = id(of: tab), tabs[id] != nil
        else { return }
        tabs.front = id
    }

    /// Whether `url` is on another site than `address`, whose subdomains are the same site.
    nonisolated static func leaves(_ address: String, for url: URL) -> Bool {
        guard let site = AgentSites.site(of: address), let next = AgentSites.site(of: url.absoluteString) else {
            return true
        }
        return !AgentSites.covers(site, next) && !AgentSites.covers(next, site)
    }

    /// Opens a link beside the page it is on.
    private func openBeside(_ address: String, from tab: BrowserTab) {
        guard let from = id(of: tab) ?? tabs.front else { return }
        use(from)
        putBeside(tabs.open(address, from: from, inFront: false))
    }
}
