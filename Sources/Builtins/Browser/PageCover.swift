// The card's own colour over a page until it draws something: WebKit shows white till then, also in a dark theme.
import AppKit
import DesignKit
import KelpKit
import WebKit

@MainActor
final class PageCover {
    let plate = FillStack()
    /// Limit: a page that never ends loading, and whose first drawing WebKit doesn't tell of, waits for the clock.
    var longest: TimeInterval = 3
    fileprivate let clock = Debounce()

    init() {
        plate.fill = .cardGround
        plate.isHidden = true
    }
}

extension BrowserTab {
    /// Takes the start page away and covers the page. `answered`: its document is here, so it draws soon.
    func hideUndrawn(answered: Bool = false) {
        let cover = meter.cover
        if cover.plate.superview == nil { web.pin(cover.plate) }   // under the line that says how far it has loaded
        ports.isHidden = true
        cover.plate.isHidden = false
        if answered { cover.clock.after(cover.longest) { [weak self] in self?.showDrawn() } }
    }

    func showDrawn() {
        meter.cover.clock.cancel()
        meter.cover.plate.isHidden = true
        noteSeen()
    }

    /// Whether the page shows, not the start page or the cover.
    var hasDrawn: Bool { ports.isHidden && meter.cover.plate.isHidden }

    /// A tab whose first address turned out to be a download, or was stopped, has no page: it shows the start page.
    func uncoverIfNothingCame() {
        guard web.url == nil, !web.isLoading, !meter.cover.plate.isHidden else { return }
        showDrawn()
        ports.isHidden = false
    }
}
