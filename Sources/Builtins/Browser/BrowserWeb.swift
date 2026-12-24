// The page's web view, its menu on a link, and the line that says where the link under the pointer goes.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

/// Where words typed in the address bar are searched for.
enum SearchEngine: String, SettingValue, CaseIterable {
    case duckduckgo, google, bing, yandex, brave, ecosia
    var name: String {
        switch self {
        case .duckduckgo: "DuckDuckGo"
        case .google: "Google"
        case .bing: "Bing"
        case .yandex: "Yandex"
        case .brave: "Brave Search"
        case .ecosia: "Ecosia"
        }
    }
    /// The address the words go at the end of.
    var address: String {
        switch self {
        case .duckduckgo: "https://duckduckgo.com/?q="
        case .google: "https://www.google.com/search?q="
        case .bing: "https://www.bing.com/search?q="
        case .yandex: "https://yandex.com/search/?text="
        case .brave: "https://search.brave.com/search?q="
        case .ecosia: "https://www.ecosia.org/search?q="
        }
    }
}

extension SettingKeys {
    static let search = Setting("browser.search", SearchEngine.duckduckgo)
}

/// WebKit's own menu on a link says "New Window", which here is a tab.
final class BrowserWeb: WKWebView {
    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        leaveKeyboard()
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Keeps the keyboard where the user has it. A page's script can focus a field, and WebKit then takes the keyboard
    /// for the page: from the address being typed, a terminal, or the page beside. A click or Kelp gives it one.
    /// Limit: WebKit's switch for it isn't public. Without it a page takes the keyboard as before.
    private func leaveKeyboard() {
        let name = Selector(("_setShouldSuppressFirstResponderChanges:"))
        guard responds(to: name), let method = method(for: name) else { return }
        typealias Set = @convention(c) (NSObject, Selector, Bool) -> Void
        unsafeBitCast(method, to: Set.self)(self, name, true)
    }

    /// How a link opens from the menu: in a tab behind, over the page, or beside it.
    enum Way { case behind, look, split }
    /// What was chosen for the window WebKit asks for next (`createWebViewWith`), which knows the link's address.
    var way: Way?
    private var menuClosed = Date.distantPast
    /// A window that comes right after the menu was chosen in it, which WebKit doesn't count as the user's click.
    var menuJustClosed: Bool { menuClosed.timeIntervalSinceNow > -1 }
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        menuClosed = .now
    }
    /// Whether the page is in the browser, where a link can open beside and over it.
    var inPlace = false
    /// What the extensions add to the menu.
    var more: () -> [NSMenuItem] = { [] }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        way = nil
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "WKMenuItemIdentifierOpenLinkInNewWindow": offer(item, in: menu)
            case "WKMenuItemIdentifierOpenImageInNewWindow": item.title = String(localized: "Open Image in New Tab")
            case "WKMenuItemIdentifierOpenMediaInNewWindow": item.title = String(localized: "Open Video in New Tab")
            case "WKMenuItemIdentifierOpenFrameInNewWindow": item.title = String(localized: "Open Frame in New Tab")
            default: break
            }
        }
        let more = more()
        if !more.isEmpty { menu.addItem(.separator()) }
        more.forEach(menu.addItem)
    }

    private func offer(_ item: NSMenuItem, in menu: NSMenu) {
        item.title = String(localized: "Open Link in New Tab")
        guard inPlace, let action = item.action else { return }
        let ways: [(String, Way)] = [
            (item.title, .behind), (String(localized: "Quick Look at Link"), .look),
            (String(localized: "Open Link in Split View"), .split)
        ]
        let at = menu.index(of: item)
        menu.removeItem(item)
        for (index, (title, way)) in ways.enumerated() {
            let choice = menu.add(title) { [weak self] in
                self?.way = way
                NSApp.sendAction(action, to: item.target, from: item)   // WebKit's own item, which knows the link
            }
            menu.removeItem(choice)
            menu.insertItem(choice, at: at + index)
        }
    }
}

/// Where the link under the pointer goes, in the page's corner.
@MainActor
final class LinkLine: NSView {
    static let handler = "kelpLink"
    /// Tells the address of the link the pointer comes on, and "" when it leaves.
    static let script = """
        (() => {
            let last = '';
            const say = to => { if (to !== last) webkit.messageHandlers.\(handler).postMessage(last = to); };
            addEventListener('mouseover', e => {
                const link = e.composedPath().find(n => n.localName === 'a' && n.href);
                say(link ? String(link.href.baseVal ?? link.href).slice(0, 600) : '');
            }, true);
            addEventListener('mouseout', e => { if (!e.relatedTarget) say(''); }, true);
        })()
        """
    let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        label.font = .ui(TextSize.caption)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let words = NSView()
        words.pin(
            label,
            inset: NSEdgeInsets(
                top: Metrics.gapTight, left: Metrics.gapWide, bottom: Metrics.gapTight, right: Metrics.gapWide))
        pin(FloatingCard(words, radius: Metrics.radiusMD))
        alphaValue = 0
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // the page under it takes the clicks

    func show(_ address: String) {
        if !address.isEmpty { label.stringValue = BrowserHistory.shown(address) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Motion.fast)
            animator().alphaValue = address.isEmpty ? 0 : 1
        }
    }
}

extension BrowserTab {
    /// Follows the links under the pointer, and gives the page's menu its ways to open one.
    func followLinks() {
        (web as? BrowserWeb)?.inPlace = true
        let content = web.configuration.userContentController
        content.addUserScript(
            WKUserScript(
                source: LinkLine.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        content.add(WeakHandler(self), contentWorld: Self.world, name: LinkLine.handler)
        guard let body = web.superview else { return }
        linkLine.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(linkLine)
        NSLayoutConstraint.activate([
            linkLine.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: Metrics.gapWide),
            linkLine.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -Metrics.gapWide),
            linkLine.widthAnchor.constraint(lessThanOrEqualTo: body.widthAnchor, multiplier: 0.6)
        ])
    }
}
