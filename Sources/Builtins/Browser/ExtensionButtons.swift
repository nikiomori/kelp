// The extensions' own buttons: in the page's bar, as in other browsers, and in the menu of the puzzle at the foot of
// the tabs' list, with what they add to the page's menu and its keys.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

@available(macOS 15.4, *)
extension WebExtensions {
    /// The most that stand in the page's bar; the menu has them all.
    static let inBar = 4

    /// Those that run and have a button, in the order they were added.
    private func shown(on page: BrowserTab?) -> [(one: AddedExtension, action: WKWebExtension.Action)] {
        added.compactMap { one in running[one.id]?.action(for: page).map { (one, $0) } }
    }

    /// Whether one that has no room in the page's bar has something to say: the puzzle is lit for it.
    func hasNews(on page: BrowserTab?) -> Bool {
        shown(on: page).dropFirst(Self.inBar).contains { $0.action.hasUnreadBadgeText }
    }

    /// Does what an extension's button does on a page; the window it opens hangs from `view`.
    private func press(_ id: String, on page: BrowserTab?, from view: NSView) {
        guard let context = running[id] else { return }
        anchor = view
        if let page { context.userGesturePerformed(in: page) }
        // Its window's page wears the look it will be shown in from the start (see `presentActionPopup`).
        context.action(for: page)?.popupWebView?.appearance = view.effectiveAppearance
        if context.action(for: page)?.presentsPopup != true, let start = Self.startPage(of: context) {
            place?.open(start.absoluteString, inPrivate: false)
        }
        context.performAction(for: page)
    }

    /// The page one puts in place of an empty tab (Momentum has nothing else): its button opens it, as ⌘T is Kelp's.
    static func startPage(of context: WKWebExtensionContext) -> URL? {
        let pages = context.webExtension.manifest["chrome_url_overrides"] as? [String: Any]
        return (pages?["newtab"] as? String).flatMap { URL(string: $0, relativeTo: context.baseURL)?.absoluteURL }
            .flatMap { $0.host == context.baseURL.host ? $0 : nil }
    }

    private func icon(_ id: String, _ action: WKWebExtension.Action) -> NSImage {
        let size = NSSize(width: Metrics.iconSlot, height: Metrics.iconSlot)
        guard let icon = (action.icon(for: size) ?? running[id]?.webExtension.icon(for: size))?.copy() as? NSImage
        else { return .symbol("puzzlepiece.extension") }
        icon.size = size
        return icon
    }

    /// The puzzle's menu: what each one's button does on the page in front, and the ways to add more.
    func menu(from button: NSView) -> NSMenu {
        let menu = NSMenu(), front = place?.ownPage
        for (one, action) in shown(on: front) {
            let item = menu.add(action.label.isEmpty ? one.name : action.label) { [weak self] in
                self?.press(one.id, on: front, from: button)
            }
            item.image = icon(one.id, action)
            item.isEnabled = action.isEnabled
            if !action.badgeText.isEmpty { item.badge = NSMenuItemBadge(string: action.badgeText) }
        }
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        addItems(to: menu)
        menu.addItem(.separator())
        menu.add(String(localized: "Extensions Settings…")) { [weak self] in self?.showSettings() }
        return menu
    }
    private func showSettings() {
        app.extensions.run(
            "workbench.openSettings", ["section": .string("browser"), "group": .string("Browser Extensions")])
    }

    /// A button's own menu: what the extension puts there, its options, and the way to be rid of it.
    func menu(of one: AddedExtension, on page: BrowserTab?) -> NSMenu {
        let menu = NSMenu(), own = running[one.id]?.action(for: page)?.menuItems ?? []
        own.forEach(menu.addItem)
        if !own.isEmpty { menu.addItem(.separator()) }
        if let options = running[one.id]?.optionsPageURL {
            menu.add(String(localized: "Options…")) { [weak self] in
                self?.place?.open(options.absoluteString, inPrivate: false)
            }
        }
        menu.add(String(localized: "Turn Off")) { [weak self] in self?.turn(one.id, on: false) }
        menu.add(String(localized: "Remove…")) { [weak self] in Task { await self?.remove(one) } }
        menu.addItem(.separator())
        menu.add(String(localized: "Extensions Settings…")) { [weak self] in self?.showSettings() }
        return menu
    }

    /// Shows the buttons in a page's bar. One that is there already stays, so the window it opened does too.
    fileprivate func show(in row: NSStackView, of page: BrowserTab) {
        let all = shown(on: page).prefix(Self.inBar)
        for view in row.arrangedSubviews where !all.contains(where: { $0.one.id == view.identifier?.rawValue }) {
            view.removeFromSuperview()
        }
        for (index, (one, action)) in all.enumerated() {
            let there = row.arrangedSubviews.first { $0.identifier?.rawValue == one.id } as? IconButton
            let button = there ?? IconButton(nil, tip: "") {}
            if there == nil {
                button.identifier = NSUserInterfaceItemIdentifier(one.id)
                row.insertArrangedSubview(button, at: index)
                button.onClick = { [weak self, weak page, weak button] in
                    if let button { self?.press(one.id, on: page, from: button) }
                }
            }
            button.image = Self.badged(icon(one.id, action), action.badgeText)
            button.toolTip = action.label.isEmpty ? one.name : action.label
            button.isEnabled = action.isEnabled
            button.menu = menu(of: one, on: page)
        }
        row.isHidden = all.isEmpty
    }

    /// An icon with the few letters an extension puts on it (how many ads it stopped) at its corner.
    private static func badged(_ icon: NSImage, _ text: String) -> NSImage {
        guard !text.isEmpty else { return icon }
        let side = Metrics.iconButton
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { all in
            icon.draw(in: all.insetBy(dx: (side - icon.size.width) / 2, dy: (side - icon.size.height) / 2))
            let words = NSAttributedString(
                string: String(text.prefix(4)),
                attributes: [
                    .font: NSFont.uiDigits(TextSize.micro, weight: .semibold),
                    .foregroundColor: NSColor.windowBackgroundColor
                ])
            let size = words.size(), high = size.height
            let wide = min(max(size.width + Metrics.gapTight, high), side)
            let plate = NSRect(x: side - wide, y: 0, width: wide, height: high)
            NSColor.labelColor.setFill()
            NSBezierPath(roundedRect: plate, xRadius: high / 2, yRadius: high / 2).fill()
            words.draw(at: NSPoint(x: plate.midX - size.width / 2, y: plate.midY - size.height / 2))
            return true
        }
    }

    /// What the extensions add to the menu of a page.
    func items(for page: BrowserTab) -> [NSMenuItem] {
        added.flatMap { running[$0.id]?.menuItems(for: page) ?? [] }
    }
    /// Whether a key was one of theirs.
    fileprivate func takes(_ event: NSEvent) -> Bool {
        running.values.contains { $0.performCommand(for: event) }
    }
}

@available(macOS 15.4, *)
extension BrowserTab {
    /// Gives the page the extensions' buttons, their items in its menu and their keys.
    func followExtensions(_ box: BrowserBox) {
        guard home != nil, !isPrivate else { return }
        let all = WebExtensions.of(app)
        if let url = URL(string: start), let context = all.controller.extensionContext(for: url) {
            asked.extensionPage = url.host
            all.hold(web, of: context)
        }
        track(owner: self) { [weak self] in
            Values(all.changes, all.added, Set(all.running.keys), self?.page.url)
        } changed: { [weak self] _ in
            if let self { all.show(in: placeBar.extensions, of: self) }
        }
        box.command = { all.takes($0) }
    }
}
