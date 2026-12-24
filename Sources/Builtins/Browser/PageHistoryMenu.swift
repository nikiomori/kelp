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

    /// The nearest page first.
    package func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let list = web.backForwardList
        for item in (menu === back.menu ? list.backList.reversed() : list.forwardList).prefix(15) {
            let address = item.url.absoluteString, title = item.title ?? ""
            menu.add(title.isEmpty ? BrowserHistory.shown(address) : title) { [weak self] in
                self?.web.go(to: item)
            }.image = SiteIcons.of(app).icon(address) ?? .symbol("globe")
        }
    }
}
