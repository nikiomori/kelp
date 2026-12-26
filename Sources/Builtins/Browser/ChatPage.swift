// A chat's page in the browser's half, in place of the user's own tab: on a card there, under a row that says what it
// is and whose. Which page it is, the shell decides (`Workbench.chatPage`).
import AppKit
import DesignKit
import KelpKit
import WorkbenchKit

extension BrowserPlace {
    /// The user's own tab that shows; nil while a chat's page is in its place.
    var shownTab: String? { guest == nil ? tabs.front : nil }
    /// The page in front as extensions may see it: never a chat's, nor a private one.
    var ownPage: BrowserTab? { frontPage.flatMap { $0.home == nil || $0.isPrivate ? nil : $0 } }

    /// Brings one of the user's own tabs in front, in whichever space it is.
    func bring(_ id: String) {
        all.show(id)
        app.workbench.choseOwnTab()
    }

    func show(page: TabContent?, of chat: String?) {
        let left = guest, page = page as? BrowserTab
        guard page !== left else { return }
        left?.leavePlace()
        page?.stand(in: self, of: chat)
        guest = page
        // On its way out of sight the half loads no tab of the user's.
        if app.workbench.inPlace { showFront() } else { pages.show([], in: nil, front: nil) }
    }

    /// Opens a chat's page, or its helper's that shows there, in a tab of the user's own, with their logins. The chat
    /// keeps its own.
    func keep(_ tab: BrowserTab) {
        let page = tab.shownPage, address = TabURI.pageURL(page.uri)
        if page.previewFile == nil {
            opens(address)
        } else {   // no address that an empty tab could go to
            follow(address)
            tabs.closeBlank()
        }
        app.workbench.showWeb()
    }
}

extension BrowserTab {
    /// Whether there is anything to keep: a page that never went anywhere is empty.
    var canKeep: Bool { home == nil && !["", "about:blank"].contains(TabURI.pageURL(shownPage.uri)) }

    fileprivate func stand(in place: BrowserPlace, of chat: String?) {
        guard let whole = pageArea.superview else { return }
        let whose = NSTextField(labelWithString: "")
        let bar = placeBar.row(of: whose, sight: app.workbench.sightButton(over: .web))
        placeBar.keep.onClick = { [weak self, weak place] in self.map { place?.keep($0) } }
        view.pin(placeBar.stack(bar, over: whole, on: app.workbench.placeCard()))
        track(owner: bar) { [weak self] in
            // A helper's page may be on show.
            Values(self.map { ObjectIdentifier($0.shownPage) }, self?.canKeep ?? false)
        } changed: { [weak self] _ in
            guard let self else { return }
            placeBar.fill(from: shownPage)
            placeBar.keep.isEnabled = canKeep
        }
        track(owner: whose) { [app] in
            chat.flatMap(app.session).map(app.catalog.displayName)
        } changed: { [weak whose] in
            whose?.stringValue = $0.map { String(localized: "of \($0)") } ?? ""
        }
    }
    /// Back as it stands beside its chat.
    fileprivate func leavePlace() {
        guard let whole = pageArea.superview, let stood = placeBar.card?.superview else { return }
        placeBar.leave()
        view.pin(whole)
        stood.removeFromSuperview()
    }
}
