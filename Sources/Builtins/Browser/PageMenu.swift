// The menu a right click opens on a page: WebKit's items, and Kelp's for the link, the picture or the words under it.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

/// What a right click was on. The page says it just before WebKit asks for the menu.
struct PageSpot: Equatable {
    var link = "", image = "", words = ""
    /// Whether it was on a picture, also one with no address of its own to open (`data:`).
    var pictured = false
    /// Whether the words are what the user typed in a field.
    var typed = false
    /// Whether it was in a frame, which can't say where that is on the whole page.
    var isFramed = false
    static let handler = "kelpSpot"
    /// Limit: an address too long to hand over is left out, and so are the items that need it.
    static let script = """
        addEventListener('contextmenu', e => {
            const on = e.composedPath(), at = name => on.find(n => n.localName === name);
            const link = on.find(n => n.localName === 'a' && n.href), image = at('img');
            const field = at('input') || at('textarea');
            globalThis.kelpOn = { link, image };   // for the field under it (PageWords.swift)
            const short = to => to.length > 8000 ? '' : to;
            webkit.messageHandlers.\(handler).postMessage({
                link: short(link ? String(link.href.baseVal ?? link.href) : ''),
                image: short(image ? image.currentSrc || image.src : ''),
                pictured: image ? 'yes' : '',
                words: (field?.type === 'password' ? ''
                    : field ? field.value.slice(field.selectionStart ?? 0, field.selectionEnd ?? 0)
                    : String(getSelection())).slice(0, \(BrowserTab.inlineMost)),
                typed: field ? 'yes' : ''
            });
        }, true)
        """
    init(_ said: Any? = nil, isFramed: Bool = false) {
        self.isFramed = isFramed
        let said = said as? [String: String] ?? [:]
        words = said["words"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        (link, image, typed) = (Self.web(said["link"]), Self.web(said["image"]), said["typed"] == "yes")
        pictured = said["pictured"] == "yes" || !image.isEmpty
    }
    /// An address a tab can open; the page wrote it.
    private static func web(_ address: String?) -> String {
        guard let address, let scheme = URL(string: address)?.scheme?.lowercased() else { return "" }
        return ["http", "https"].contains(scheme) ? address : ""
    }
}

extension BrowserTab {
    func followMenus() {
        (web as? BrowserWeb)?.onMenu = { [weak self] in self?.fill($0, at: $1) }
        address.items = { [weak self] in self?.addressMenu() }
    }

    /// Adds what Kelp can do with what is under the pointer to the menu WebKit made. `spot` is empty when the page
    /// couldn't say it (a PDF).
    func fill(_ menu: NSMenu, at spot: PageSpot) {
        if let copy = menu.its("CopyLink") { addLink(spot, to: menu, copy) }
        if spot.pictured, spot.link.isEmpty, home != nil {
            menu.put(at: 0) { addSend(.picture(spot.image), to: $0, under: true) }
        }
        if let last = menu.its("CopyImage") ?? menu.its("DownloadImage"), !spot.image.isEmpty {
            menu.put(after: last) { $0.add(String(localized: "Copy Image Address")) { Self.copy(spot.image) } }
        }
        if let search = menu.its("SearchWeb"), !spot.words.isEmpty { addSearch(spot, to: menu, search) }
        // Only a click on nothing in particular has these.
        if let last = ["Reload", "GoForward", "GoBack"].compactMap(menu.its).first { addPage(to: menu, after: last) }
        if canWatch, spot.image.isEmpty {
            menu.put(before: menu.its("InspectElement")) { part in
                part.addItem(.separator())
                addWatch(to: part)
            }
        }
        let more = extensionItems()
        guard !more.isEmpty else { return }
        menu.put(before: menu.its("InspectElement")) { part in
            part.addItem(.separator())
            more.forEach(part.addItem)
        }
    }

    private func addLink(_ spot: PageSpot, to menu: NSMenu, _ copy: NSMenuItem) {
        let link = spot.link
        guard let home, !link.isEmpty, let open = menu.its("OpenLinkInNewWindow") else { return }
        menu.put(after: open) {
            for (name, way) in [
                (String(localized: "Open Link in New Tab"), BrowserWeb.Way.behind),
                (String(localized: "Quick Look at Link"), .look),
                (String(localized: "Open Link in Split View"), .split)
            ] {
                $0.add(name) { [weak self] in if let self { home.open(link, as: way, from: self) } }
            }
            defer { addSend(spot.pictured ? .picture(spot.image) : .link(link), to: $0, over: true, under: true) }
            guard !isPrivate else { return }
            if home.all.kept.spaces.count > 1 {
                let spaces = NSMenu()
                for space in home.all.kept.spaces {
                    spaces.add(space.name, symbol: space.icon) { home.open(link, in: space.id, inFront: false) }
                }
                $0.add(String(localized: "Open Link in Space"), submenu: spaces)
            }
            $0.add(String(localized: "Open Link in Private Tab")) { [weak self] in home.open(private: link, from: self)
            }
        }
        menu.removeItem(open)
    }

    /// The user's own search in a tab here, in place of WebKit's, which goes to the Mac's browser.
    private func addSearch(_ spot: PageSpot, to menu: NSMenu, _ search: NSMenuItem) {
        guard let home else { return }
        let engine = app.settings[SettingKeys.search]
        let words = spot.words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        menu.put(after: search) {
            $0.add(String(localized: "Search \(engine.name) for “\(Self.short(words))”")) { [weak self] in
                home.open(Self.search(words, with: engine), from: self)
            }
            if !spot.typed { addSend(.words(spot.words), to: $0, over: true) }
        }
        menu.removeItem(search)
    }

    private func addPage(to menu: NSMenu, after last: NSMenuItem) {
        guard let url = page.url, !url.absoluteString.hasPrefix(PlaceTabs.blank) else { return }
        menu.put(after: last) { part in
            part.addItem(.separator())
            part.add(String(localized: "Copy Address")) { [weak self] in self?.copyAddress() }
            part.add(String(localized: "Save Page"), submenu: saveMenu())
            part.add(String(localized: "Print Page…")) { [weak self] in self?.printPage() }
            if reader.canRead { part.add(reader.name) { [weak self] in self?.reader.toggle() } }
            if translation.offers {
                part.add(translation.name) { [weak self] in self?.translation.toggle() }
            }
            part.add(String(localized: "This Site"), submenu: siteMenu())
            addSend(.page, to: part, over: true)
            if canSendPart {
                part.add(String(localized: "Send Part of This Page…"), symbol: "rectangle.dashed") { [weak self] in
                    self?.sendPart()
                }
            }
        }
    }

    /// The menu of the address in the bar, while it isn't edited.
    func addressMenu() -> NSMenu {
        let menu = NSMenu(), isBlank = page.url.map { $0.absoluteString.hasPrefix(PlaceTabs.blank) } ?? true
        menu.autoenablesItems = false
        menu.add(String(localized: "Copy Address")) { [weak self] in self?.copyAddress() }.isEnabled = !isBlank
        menu.add(String(localized: "Copy as Markdown Link")) { [weak self] in
            guard let page = self?.page, let url = page.url?.absoluteString else { return }
            let title = page.title.flatMap { $0.isEmpty ? nil : $0 } ?? BrowserHistory.shown(url)
            Self.copy("[\(title.replacing(#/[\[\]]/#, with: ""))](\(url))")
        }.isEnabled = !isBlank
        let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        menu.add(String(localized: "Paste and Go")) { [weak self] in
            self?.address.stringValue = pasted ?? ""
            self?.go()
        }.isEnabled = pasted?.isEmpty == false
        if !isBlank {
            menu.addItem(.separator())
            menu.add(String(localized: "This Site"), submenu: siteMenu())
        }
        return menu
    }

    private func extensionItems() -> [NSMenuItem] {
        if #available(macOS 15.4, *), home != nil, !isPrivate { return WebExtensions.of(app).items(for: self) }
        return []
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension NSMenu {
    /// One of WebKit's own items, by its name there.
    fileprivate func its(_ name: String) -> NSMenuItem? {
        items.first { $0.identifier?.rawValue == "WKMenuItemIdentifier" + name }
    }
    fileprivate func put(after item: NSMenuItem, _ fill: (NSMenu) -> Void) { put(at: index(of: item) + 1, fill) }
    /// Without the item, at the end.
    fileprivate func put(before item: NSMenuItem?, _ fill: (NSMenu) -> Void) {
        guard let item else { return put(at: items.count, fill) }
        let at = index(of: item)
        put(at: at > 0 && items[at - 1].isSeparatorItem ? at - 1 : at, fill)
    }
    fileprivate func put(at: Int, _ fill: (NSMenu) -> Void) {
        let part = NSMenu()
        fill(part)
        for (index, item) in part.items.enumerated() {
            part.removeItem(item)
            insertItem(item, at: at + index)
        }
    }
}
