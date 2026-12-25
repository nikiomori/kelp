import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import WorkbenchKit

/// The ⋯ menu on a browser tab's bar: printing and saving the page, what its site may do, a developer's things, and the
/// Mac's other browser.
@MainActor
extension BrowserTab {
    @objc func openExternal() { if let url = web.url { PreviewLinks.openInBrowser(url) } }

    static func openIn(_ browser: (name: String, icon: NSImage)?) -> String {
        browser.map { String(localized: "Open in \($0.name)") } ?? String(localized: "Open in Browser")
    }

    /// Returns the name and icon of the browser a page goes to from here, so the button says where.
    static func defaultBrowser() -> (name: String, icon: NSImage)? {
        guard let app = PreviewLinks.otherBrowser else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: Metrics.appIcon, height: Metrics.appIcon)
        return ((FileManager.default.displayName(atPath: app.path) as NSString).deletingPathExtension, icon)
    }

    @objc func showMore(_ sender: NSButton) { sender.popUpMenuBelow(moreMenu(from: sender)) }

    /// First what this page alone has now, then what any page can do, each kind in a list of its own.
    func moreMenu(from sender: NSView) -> NSMenu {
        let menu = NSMenu()
        addNow(to: menu, from: sender)
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let first = menu.items.count
        menu.add(String(localized: "Print Page…")) { [weak self] in self?.printPage() }
        menu.add(String(localized: "Save Page"), submenu: saveMenu())
        if let home, let id = home.id(of: self) { home.addGive(to: menu, id) }
        menu.add(String(localized: "This Site"), submenu: siteMenu())
        menu.add(String(localized: "Developer"), submenu: developerMenu())
        menu.addItem(.separator())
        menu.add(Self.openIn(Self.defaultBrowser())) { [weak self] in self?.openExternal() }
        // An empty tab has no page to do these with.
        menu.autoenablesItems = false
        if page.url.map({ $0.absoluteString.hasPrefix(PlaceTabs.blank) }) ?? true {
            for item in menu.items[first...] { item.isEnabled = false }
        }
        return menu
    }

    private func addNow(to menu: NSMenu, from sender: NSView) {
        if recording != nil {
            menu.add(String(localized: "Stop Recording")) { [weak self] in self?.saveRecording() }
        }
        if heard.playing {
            menu.add(String(localized: "Picture in Picture")) { [weak self] in self?.floatVideo() }
        }
        if canKeep, placeBar.card == nil {
            menu.add(String(localized: "Keep in My Tabs")) { [weak self] in
                if let self { BrowserPlace.made(app).keep(self) }
            }
        }
        if let target = passwordFillTarget {
            menu.add(String(localized: "Fill Saved Password")) { [weak self, weak sender] in
                guard let self, let sender else { return }
                Task { await self.chooseSavedPassword(at: target, below: sender) }
            }
        }
        // Translating is a button of the bar; what is for every page in the language comes once one is translated.
        let always = app.settings[SettingKeys.translateAlways]
        if translation.offers, let language = translation.language.map(PageTranslation.base),
            translation.on || always.contains(language)
        {
            menu.add(String(localized: "Always Translate \(PageTranslation.name(language))")) { [weak self] in
                let rest = always.filter { $0 != language }
                self?.app.settings.set(
                    SettingKeys.translateAlways, rest.count < always.count ? rest : rest + [language])
            }.state = always.contains(language) ? .on : .off
        }
        if #available(macOS 15.4, *), home != nil, !isPrivate, !WebExtensions.of(app).running.isEmpty {
            menu.add(String(localized: "Extensions"), submenu: WebExtensions.of(app).menu(from: sender))
        }
    }

    func saveMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(String(localized: "Save as PDF…")) { [weak self] in Task { await self?.savePDF() } }
        menu.add(String(localized: "Copy Screenshot")) { [weak self] in self?.copyScreenshot() }
        if recording == nil {
            menu.addItem(.separator())
            menu.add(String(localized: "Record Video")) { [weak self] in self?.recordFromMenu(gif: false) }
            menu.add(String(localized: "Record GIF")) { [weak self] in self?.recordFromMenu(gif: true) }
        }
        return menu
    }

    func siteMenu() -> NSMenu {
        let menu = NSMenu()
        if let site, !isPrivate {
            menu.add(String(localized: "Always Mute This Site")) { [weak self] in self?.toggleSiteMute(site) }
                .state = SiteList.muted.has(site, app) ? .on : .off
            addLook(to: menu)
            if let home, let url = page.url?.absoluteString {
                home.addRule(to: menu, for: url)
                menu.add(String(localized: "Follow Its News in a Folder")) { Task { await home.feeds.add(url) } }
            }
        }
        addCapture(to: menu)
        addNews(to: menu)
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.add(String(localized: "Clear Cookies and Data for This Site…")) { [weak self] in self?.clearSiteData() }
        return menu
    }

    private func developerMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(String(localized: "Reload Ignoring Cache")) { [weak self] in self?.reloadPage(fromOrigin: true) }
        if inspector != nil {
            menu.add(String(localized: "Web Inspector")) { [weak self] in self?.toggleInspector() }
                .state = inspectorShows ? .on : .off
        }
        return menu
    }
    /// Saves the whole page, as long as it is, as one page of a PDF. Print… makes sheets of paper.
    func savePDF() async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = Self.fileName(page.title ?? page.url?.host ?? "")
        guard await runSheet(panel, on: web.window) == .OK, let file = panel.url else { return }
        do {
            try await web.pdf().write(to: file)
            Banner.show(String(localized: "Saved \(file.lastPathComponent)"))
        } catch {
            Banner.show(
                String(localized: "Couldn’t save the page: \(error.localizedDescription)"), style: .error)
        }
    }
    /// A page's title as a file's name.
    static func fileName(_ title: String) -> String {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\n")).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return name.isEmpty ? String(localized: "Page") : String(name.prefix(100))
    }

    func copyScreenshot() {
        web.takeSnapshot(with: nil) { img, _ in   // WebKit calls back on the main thread
            MainActor.assumeIsolated {
                guard let img else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([img])
                Banner.show(String(localized: "Screenshot copied"))
            }
        }
    }

    /// Asks first, because it signs the person out of the site.
    func clearSiteData() {
        guard let host = web.url?.host else {
            NSSound.beep()
            return
        }
        Task { [weak self] in
            guard
                await confirm(
                    String(localized: "Clear \(host)’s cookies and data?"),
                    detail: String(localized: "You’re signed out of it, and the page loads again."),
                    action: String(localized: "Clear"), destructive: true)
            else { return }
            self?.removeSiteData(host)
        }
    }

    /// Returns the work, which takes as long as WebKit needs to list what every site keeps.
    @discardableResult
    func removeSiteData(_ host: String) -> Task<Void, Never> {
        let store = web.configuration.websiteDataStore, types = WKWebsiteDataStore.allWebsiteDataTypes()
        return Task { [weak self] in
            let mine = await store.dataRecords(ofTypes: types).filter { Self.covers($0.displayName, host) }
            guard self != nil else { return }
            let domains = mine.map(\.displayName) + [host]
            await Self.signIns(in: store) {
                try await $0.signedOut { origin in
                    URL(string: origin)?.host.map { host in domains.contains { Self.covers($0, host) } } == true
                }
            }
            await store.removeData(ofTypes: types, for: mine)
            Banner.show(String(localized: "Cleared \(host)’s cookies and data"))
            self?.web.reload()
        }
    }
}
