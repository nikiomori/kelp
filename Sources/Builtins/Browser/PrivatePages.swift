// The browser's private space: its tabs' cookies and storage are only in memory, nothing says later where they went,
// and it is gone with its last tab, or with Kelp.
import KelpKit
import WebKit

extension PlaceSpaces {
    static let privateIcon = "eye.slash"
    /// Whether the space that shows is the private one.
    var isPrivate: Bool { spaces.first { $0.id == current }?.isPrivate == true }

    /// What is written down: every space but the private one.
    var kept: PlaceSpaces {
        var kept = self
        kept.spaces.removeAll { $0.isPrivate == true }
        if !kept.spaces.contains(where: { $0.id == current }), !kept.spaces.isEmpty { kept.current = kept.alwaysOpen }
        return kept
    }

    /// Shows the private space, made if there is none yet, with a new tab in front.
    mutating func openPrivate() {
        if let there = spaces.first(where: { $0.isPrivate == true }) {
            current = there.id
        } else {
            let name = String(localized: "Private Tabs")
            let made = Space(id: UUID().uuidString, name: name, icon: Self.privateIcon, isPrivate: true)
            spaces.append(made)
            current = made.id
        }
        guard tabs[tabs.front]?.address != PlaceTabs.blank else { return }
        if let empty = tabs.new { tabs.front = empty.id } else { tabs.open(PlaceTabs.blank) }
    }
}

extension BrowserPlace {
    /// Where the pages of a space keep their cookies, if not with the rest: a store of its own, or the private space's,
    /// which lives as long as it does.
    func store(in space: String?) -> WKWebsiteDataStore? {
        if let own = all.logins(of: space) { return WKWebsiteDataStore(forIdentifier: own) }
        guard all.spaces.first(where: { $0.id == space })?.isPrivate == true else { return nil }
        let store = privateStore ?? .nonPersistent()
        privateStore = store
        return store
    }

    func newPrivateTab() {
        closeGlance()
        all.openPrivate()
        app.workbench.showWeb()
    }
    /// Opens a link among the private tabs, in front.
    func open(private link: String, from page: BrowserTab? = nil) {
        newPrivateTab()
        comeForward(from: page)
        go(link)
    }
}

extension BrowserTab {
    /// Whether the user's page is a private one, as its cookies are: nothing it does is written down.
    var isPrivate: Bool { !agent && !web.configuration.websiteDataStore.isPersistent }
}
