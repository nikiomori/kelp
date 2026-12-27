// The pages behind Back and Forward: a list under the arrow, held or right-clicked, as in the window's own bar.
import AppKit
import DesignKit
import KelpKit
import WebKit

extension BrowserTab: NSMenuDelegate {
    func followHistory() {
        for arrow in [back, forward] {
            arrow.menu = NSMenu()
            arrow.menu?.delegate = self
            arrow.onHold = { [weak arrow] in
                guard let arrow, let menu = arrow.menu else { return }
                let below = arrow.isFlipped ? arrow.bounds.height + Metrics.menuDrop : -Metrics.menuDrop
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: arrow)
            }
        }
    }

    /// The page the user was on when the next one failed. WebKit doesn't count an error page as one gone to, so this is
    /// still its current one.
    private var beforeFailed: WKBackForwardListItem? {
        web.backForwardList.currentItem.flatMap { failed == nil || $0.url == failed ? nil : $0 }
    }
    var canGoBack: Bool { web.canGoBack || beforeFailed != nil }
    @objc func goBack() {
        if let beforeFailed {
            web.go(to: beforeFailed)
        } else if web.canGoBack {
            web.goBack()
        } else if home?.opener(of: self) != nil {
            home?.close(self)   // as in Safari: the page its link was on is back
        } else if leadsToAgent, pull.hasRested() {
            app.workbench.goToAgent()
        }
    }

    /// The nearest page first.
    package func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let list = web.backForwardList, behind = [beforeFailed].compactMap { $0 } + list.backList.reversed()
        for item in (menu === back.menu ? behind : list.forwardList).prefix(15) {
            let address = item.url.absoluteString, title = item.title ?? ""
            menu.add(title.isEmpty ? BrowserHistory.shown(address) : title) { [weak self] in
                self?.web.go(to: item)
            }.image = SiteIcons.of(app).icon(address) ?? .symbol("globe")
        }
    }
}
