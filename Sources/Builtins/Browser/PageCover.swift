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
    /// The line on an empty tab's page.
    fileprivate(set) var line: AddressSuggestions?
    /// What stands over a page that didn't open (PageTrouble.swift).
    var trouble: NSView?
    /// What that says, also while the page is out of view and has nothing over it.
    var says: PageTrouble?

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
        showStart(false)
        cover.plate.isHidden = false
        if answered { cover.clock.after(cover.longest) { [weak self] in self?.showDrawn() } }
    }

    /// What a blank tab shows. In the browser that has the field for its address, and the bar's waits for an address.
    func showStart(_ on: Bool) {
        ports.isHidden = !on
        guard let home else { return }
        placeBar.plate.isHidden = on
        if on, meter.cover.line == nil {
            let line = AddressSuggestions(home)
            meter.cover.line = line
            ports.pin(PlaceStart.view(home, line, in: self))
        }
    }

    /// That page's line while it shows, which is where its address is typed.
    var emptyLine: AddressSuggestions? { ports.isHidden ? nil : meter.cover.line }

    func showDrawn() {
        meter.cover.clock.cancel()
        let covered = !hasDrawn
        meter.cover.plate.isHidden = true
        if covered { showPage() }   // what another page wrote in its window stands under no site's address
        noteSeen()
    }

    /// Whether the page shows, not the start page or the cover.
    var hasDrawn: Bool { ports.isHidden && meter.cover.plate.isHidden }

    /// A tab whose first address turned out to be a download, or was stopped, has no page: it shows the start page, and
    /// one that was empty is empty again.
    func uncoverIfNothingCame() {
        if asked.gaveFile, openedByPage, home != nil { return closeIfEmpty() }   // the file came before this word
        let cover = meter.cover
        guard web.url == nil, !web.isLoading, !cover.plate.isHidden || emptyLine != nil else { return }
        if !cover.plate.isHidden { showDrawn() }
        cover.line?.leaves = false
        if start == PlaceTabs.blank { page = (URL(string: start), nil) }
        showStart(true)
    }

    /// Closes a tab that a link opened only to give a file: now, or once WebKit says that no page came. A small file
    /// can be whole before that.
    func closeIfEmpty() {
        asked.gaveFile = true
        guard openedByPage, web.url == nil, !web.isLoading else { return }
        web.evaluateJavaScript(Self.isThere, in: nil, in: Self.world) { [weak self] said in
            guard let self, web.url == nil, !web.isLoading else { return }
            // The page that opened the window can have written in it.
            if case .success(let isThere as Bool) = said, isThere { return }
            home?.close(self)
        }
    }

    /// Whether there is anything to read or see on the page.
    static let isThere = """
        !!document.body && (/\\S/.test(document.body.innerText)
            || !!document.body.querySelector('img, video, canvas, svg'))
        """
}
