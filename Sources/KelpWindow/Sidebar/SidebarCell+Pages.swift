// A screen's open web pages: the row that folds them ("3 open pages") and a row for each page.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension SidebarCell {
    /// The name a page's row shows, as its tab has it: the page's title, or its site until the tab is made.
    static func pageTitle(_ tab: String, on screen: String, _ app: AppModel) -> String {
        if let title = app.workbench.pageLooks[tab]?.title { return title }
        guard let uri = app.workbench.layouts[screen].allTabs.first(where: { $0.id == tab })?.uri else { return "" }
        return app.extensions.tabProvider(for: uri)?.placeholder?(uri).title ?? uri
    }

    /// The agents that have pages on a screen: their sessions, by tab id (`TabProvider.driven`).
    static func drivers(on screen: String, _ app: AppModel) -> [String: String] {
        app.extensions.all.tabs.compactMap(\.driven).reduce(into: [:]) { all, driven in
            all.merge(driven(screen).mapValues(\.session)) { first, _ in first }
        }
    }

    /// Lays out the row that folds a screen's pages: their icon, how many, the marks of the pages it hides, and the
    /// chevron.
    func layoutPages() {
        showSlot("safari")
        heard.symbolConfiguration = .chrome(Metrics.iconSmall)
        chevron.symbolConfiguration = .chrome(Metrics.iconSmall)
        chevron.contentTintColor = ink(.faint)
        layout(row: [slot, title, driver, heard, chevron])
    }

    /// Lays out a page's row: its icon, which turns into ✕ under the pointer, its name, and its marks.
    func layoutPage() {
        showSlot("safari")
        action.image = .symbol("xmark", String(localized: "Close Page"))
        action.toolTip = String(localized: "Close Page")
        speaker.symbolConfiguration = .chrome(Metrics.iconSmall)
        speaker.radius = nil
        speaker.linesUpDrawn = true
        speaker.onClick = { [weak self] in
            guard let self, case .page(let id, let tab) = node.kind else { return }
            app.workbench.toggleSound(page: tab, workspace: id)
        }
        layout(row: [slot, title, driver, speaker, trailing])
    }

    private func showSlot(_ symbol: String) {
        icon.image = .symbol(symbol)
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = ink(.dim)
        fillSlot(icon)
    }

    /// The count in grey. Folded, the row shows the marks of what it hides: an agent's logo, and a speaker.
    func showPages(_ screen: String) {
        let count = node.children.count, open = owner?.isCollapsed(node) == false
        title.stringValue = String(localized: "\(count) open pages")
        paint(ink(.dim))
        chevron.image = .symbol(open ? "chevron.down" : "chevron.right")
        let tabs = node.children.compactMap { if case .page(_, let tab) = $0.kind { tab } else { nil } }
        let drivers = Self.drivers(on: screen, app)
        showDriver(open ? nil : tabs.lazy.compactMap { drivers[$0] }.first)
        let sounds = open ? [] : tabs.compactMap { app.workbench.pageLooks[$0]?.sound }
        let sound = sounds.contains(.playing) ? .playing : sounds.first
        heard.isHidden = sound == nil
        heard.image = sound?.icon
        heard.contentTintColor = ink(sound == .playing ? .full : .dim)
        say([
            title.stringValue, open ? String(localized: "Expanded") : String(localized: "Collapsed"),
            driver.toolTip, sound?.icon?.accessibilityDescription
        ])
    }

    /// A page's name in full ink, then the logo of the agent that has it, its speaker, and what it weighs while it is
    /// on screen. A sleeping page is dimmed.
    func showPage(_ tab: String, on screen: String) {
        let look = app.workbench.pageLooks[tab]
        title.stringValue = Self.pageTitle(tab, on: screen, app)
        onScreen = owner?.onScreen.contains(tab) == true
        paint(ink(.full))
        icon.image = look?.icon ?? .symbol("safari")
        showDriver(Self.drivers(on: screen, app)[tab])
        speaker.isHidden = look?.sound == nil
        speaker.image = look?.sound?.icon
        speaker.toolTip = look?.sound?.action
        speaker.contentTintColor = ink(look?.sound == .playing ? .full : .dim)
        trailing.stringValue = look?.asleep == true ? String(localized: "asleep") : look?.weight ?? ""
        alphaValue = look?.asleep == true ? 0.55 : 1   // as a parked chat
        toolTip = look?.toolTip
        say([title.stringValue, driver.toolTip, look?.sound?.icon?.accessibilityDescription, trailing.stringValue])
    }

    private func showDriver(_ session: String?) {
        let session = session.flatMap(app.session)
        driver.isHidden = session == nil
        driver.image = session.flatMap { app.catalog.icon($0.agent, size: Metrics.iconSmall) }
        driver.toolTip = session.map { String(localized: "\(app.catalog.displayName($0)) has this page") }
    }
}
