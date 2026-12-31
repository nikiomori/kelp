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

    /// Whether the scripts asked for now do what the user would, as an agent's do (`BrowserTab.run`).
    @TaskLocal static var actsForUser = false
    typealias Answer = @MainActor @Sendable (Any?, (any Error)?) -> Void

    /// Kelp's own scripts, which look at the page or dress it, don't count as the user's click. WebKit takes every
    /// script of the app's for one, and a page clicked once may start sound and ask before it closes: each did, as
    /// soon as Kelp had looked for a sign-in on it. The short `evaluateJavaScript(_:)` still counts, for what the user
    /// pressed in Kelp and WebKit does only then, as putting a video over the other windows.
    /// Limit: neither call is public. Without them every script counts.
    override func __evaluateJavaScript(
        _ script: String, inFrame frame: WKFrameInfo?, in world: WKContentWorld, completionHandler: Answer? = nil
    ) {
        let name = Selector(
            ("_evaluateJavaScript:withSourceURL:inFrame:inContentWorld:withUserGesture:completionHandler:"))
        guard !Self.actsForUser, responds(to: name), let method = method(for: name) else {
            return super.__evaluateJavaScript(script, inFrame: frame, in: world, completionHandler: completionHandler)
        }
        typealias Evaluate =
            @convention(c) (
                NSObject, Selector, String, URL?, WKFrameInfo?, WKContentWorld, Bool,
                (@convention(block) (Any?, (any Error)?) -> Void)?
            ) -> Void
        unsafeBitCast(method, to: Evaluate.self)(self, name, script, nil, frame, world, false, completionHandler)
    }
    override func __callAsyncJavaScript(
        _ body: String, arguments: [String: Any]?, inFrame frame: WKFrameInfo?, in world: WKContentWorld,
        completionHandler: Answer? = nil
    ) {
        let name = Selector(
            ("_callAsyncJavaScript:arguments:inFrame:inContentWorld:withUserGesture:completionHandler:"))
        guard !Self.actsForUser, responds(to: name), let method = method(for: name) else {
            return super.__callAsyncJavaScript(
                body, arguments: arguments, inFrame: frame, in: world, completionHandler: completionHandler)
        }
        typealias Call =
            @convention(c) (
                NSObject, Selector, String, [String: Any]?, WKFrameInfo?, WKContentWorld, Bool,
                (@convention(block) (Any?, (any Error)?) -> Void)?
            ) -> Void
        unsafeBitCast(method, to: Call.self)(self, name, body, arguments, frame, world, false, completionHandler)
    }

    /// How a link opens from the menu: in a tab behind, over the page, or beside it.
    enum Way { case behind, look, split }
    /// What the last right click was on, until its menu closes.
    var spot = PageSpot()
    /// Where it was, in the view's own points.
    private(set) var clicked = NSPoint.zero
    var onMenu: (NSMenu, PageSpot) -> Void = { _, _ in }
    private var menuClosed = Date.distantPast
    /// A window that comes right after the menu was chosen in it, which WebKit doesn't count as the user's click.
    var menuJustClosed: Bool { menuClosed.timeIntervalSinceNow > -1 }
    override func rightMouseDown(with event: NSEvent) {
        spot = PageSpot()   // a page can say one and then open no menu
        super.rightMouseDown(with: event)
    }
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        (menuClosed, spot) = (.now, PageSpot())
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "WKMenuItemIdentifierOpenLinkInNewWindow": item.title = String(localized: "Open Link in New Tab")
            case "WKMenuItemIdentifierOpenImageInNewWindow": item.title = String(localized: "Open Image in New Tab")
            case "WKMenuItemIdentifierOpenMediaInNewWindow": item.title = String(localized: "Open Video in New Tab")
            case "WKMenuItemIdentifierOpenFrameInNewWindow": item.title = String(localized: "Open Frame in New Tab")
            default: break
            }
        }
        clicked = convert(event.locationInWindow, from: nil)
        onMenu(menu, spot)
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
    /// Follows what is under the pointer: the link it is on, and what a right click was on.
    func followLinks() {
        let content = web.configuration.userContentController
        for (script, name) in [(LinkLine.script, LinkLine.handler), (PageSpot.script, PageSpot.handler)] {
            content.addUserScript(
                WKUserScript(
                    source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
            content.add(WeakHandler(self), contentWorld: Self.world, name: name)
        }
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
