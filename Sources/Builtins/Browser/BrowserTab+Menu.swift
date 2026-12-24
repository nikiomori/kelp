import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import WorkbenchKit

/// The ⋯ menu on a browser tab's bar. It opens the page in the Mac's own browser, takes a screenshot or a
/// recording, and clears the site's cookies.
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

    @objc func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        menu.add(Self.openIn(Self.defaultBrowser())) { [weak self] in self?.openExternal() }
        menu.addItem(.separator())
        if translation.offers, let language = translation.language.map(PageTranslation.base) {
            menu.add(translation.name) { [weak self] in self?.translation.toggle() }
            let always = app.settings[SettingKeys.translateAlways]
            menu.add(String(localized: "Always Translate \(PageTranslation.name(language))")) { [weak self] in
                guard let self else { return }
                let rest = always.filter { $0 != language }
                app.settings.set(SettingKeys.translateAlways, rest.count < always.count ? rest : rest + [language])
                if rest.count == always.count, !translation.on { translation.toggle() }
            }.state = always.contains(language) ? .on : .off
            menu.addItem(.separator())
        }
        if #available(macOS 15.4, *), home != nil, !isPrivate, !WebExtensions.of(app).running.isEmpty {
            menu.add(String(localized: "Extensions"), submenu: WebExtensions.of(app).menu(from: sender))
        }
        menu.add(String(localized: "Reload Ignoring Cache")) { [weak self] in self?.reloadPage(fromOrigin: true) }
        menu.add(String(localized: "Print Page…")) { [weak self] in self?.printPage() }
        menu.add(String(localized: "Save as PDF…")) { [weak self] in Task { await self?.savePDF() } }
        menu.add(String(localized: "Copy Screenshot")) { [weak self] in self?.copyScreenshot() }
        if recording == nil {
            menu.add(String(localized: "Record Video")) { [weak self] in self?.recordFromMenu(gif: false) }
            menu.add(String(localized: "Record GIF")) { [weak self] in self?.recordFromMenu(gif: true) }
        } else {
            menu.add(String(localized: "Stop Recording")) { [weak self] in self?.saveRecording() }
        }
        menu.addItem(.separator())
        if let site, !isPrivate {
            menu.add(String(localized: "Always Mute This Site")) { [weak self] in self?.toggleSiteMute(site) }
                .state = SiteList.muted.has(site, app) ? .on : .off
        }
        if heard.playing {
            menu.add(String(localized: "Picture in Picture")) { [weak self] in self?.floatVideo() }
        }
        addCapture(to: menu)
        addNews(to: menu)
        if let target = passwordFillTarget {
            menu.add(String(localized: "Fill Saved Password")) { [weak self, weak sender] in
                guard let self, let sender else { return }
                Task { await self.chooseSavedPassword(at: target, below: sender) }
            }
        }
        menu.add(String(localized: "Clear Cookies and Data for This Site…")) { [weak self] in self?.clearSiteData() }
        // An empty tab has no page to do these with.
        menu.autoenablesItems = false
        if page.url.map({ $0.absoluteString.hasPrefix(PlaceTabs.blank) }) ?? true {
            for item in menu.items where item.submenu == nil { item.isEnabled = false }
        }
        menu.addItem(.separator())
        let tip = menu.addItem(
            withTitle: String(localized: "Inspect: right-click the page › Inspect Element"), action: nil,
            keyEquivalent: "")
        tip.isEnabled = false
        sender.popUpMenuBelow(menu)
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
