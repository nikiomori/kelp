// A small window for a link another app sent: its page alone, to read and close, or to keep as a tab. The tabs stay as
// they were.
import AppKit
import Core
import DesignKit
import KelpKit

extension SettingKeys {
    /// Whether links from other apps open in one.
    static let smallWindow = Setting("browser.smallWindow", false)
}

@MainActor
final class SmallWindow: NSWindow, NSWindowDelegate {
    let page: BrowserTab
    /// The space whose logins the page has.
    let space: String
    private weak var place: BrowserPlace?
    private(set) lazy var keep = TextButton(
        String(localized: "Open as a Tab"), symbol: "arrow.up.left.and.arrow.down.right"
    ) { [weak self] in
        self.map { $0.place?.keep($0) }
    }

    init(_ address: String, in place: BrowserPlace) {
        space = place.all.kept.current
        page = BrowserTab(uri: address, app: place.app, workspace: space, home: place)
        self.place = place
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        titlebarAppearsTransparent = true
        backgroundColor = .outside
        contentMinSize = NSSize(width: 480, height: 320)
        delegate = self
        let room = NSView(frame: NSRect(origin: .zero, size: contentRect(forFrameRect: frame).size))
        page.view.translatesAutoresizingMaskIntoConstraints = true
        (page.view.frame, page.view.autoresizingMask) = (room.bounds, [.width, .height])
        room.addSubview(page.view)
        contentView = room
        keep.toolTip = "⌘O"
        let bar = NSTitlebarAccessoryViewController(), held = NSView()
        held.pin(keep, inset: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: Metrics.gapWide))
        held.frame.size = held.fittingSize
        (bar.view, bar.layoutAttribute) = (held, .trailing)
        addTitlebarAccessoryViewController(bar)
        center()
        setFrameUsingName(Self.name)
        if let last = place.small.last { setFrameTopLeftPoint(last.cascadeTopLeft(from: .zero)) }
        setFrameAutosaveName(Self.name)
        track(owner: self) { [weak page] in
            page.map { ($0.page.title ?? "").isEmpty ? BrowserHistory.shown($0.uri) : $0.page.title ?? "" } ?? ""
        } changed: { [weak self] in
            self?.title = $0
        }
    }
    private static let name = "browser.small"

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        place?.close(self)
        return false
    }

    /// The keys that are for this page and not for the main window. By key code: a Russian layout sends other letters.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.keyCode {
        case 13: place?.close(self)   // W
        case 31: place?.keep(self)   // O
        case 37: page.focusAddress()   // L
        case 33: page.goBack()   // [
        case 30: page.web.goForward()   // ]
        case 17:   // T
            place?.comeForward()
            place?.newTab()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

extension BrowserPlace {
    /// Opens a link another app sent in a window of its own, when the user wants that and its site has no space of its
    /// own. Returns whether it did.
    func openAlone(_ address: String) -> Bool {
        guard app.settings[SettingKeys.smallWindow], all.rule(for: address) == nil else { return false }
        let window = SmallWindow(address, in: self)
        small.append(window)
        window.makeKeyAndOrderFront(nil)
        window.page.focus()
        return true
    }

    /// A link another app sent opens in the space its site has a rule for, else in the one that shows.
    func open(fromApp address: String) {
        if command != nil { closeCommand() }
        closeGlance()
        let ruled = all.rule(for: address).flatMap { id in all.spaces.first { $0.id == id }?.id }
        all.current = ruled ?? all.kept.current   // never the private one
        opens(address)
    }

    func small(of page: BrowserTab?) -> SmallWindow? { page.flatMap { page in small.first { $0.page === page } } }

    func close(_ window: SmallWindow) {
        letGo(of: window)
        window.page.web.loadHTMLString("", baseURL: nil)   // a download may keep the page, but not what it plays
        Task { _ = await window.page.close() }
    }

    /// Makes a tab of the window's page, as it is, in front.
    func keep(_ window: SmallWindow) {
        window.page.view.removeFromSuperview()
        letGo(of: window)
        let here = all.kept.current, isThere = all.space(window.space) != nil
        all.current = isThere && all.logins(of: window.space) != all.logins(of: here) ? window.space : here
        let id = tabs.open(window.page.uri, inFront: false)
        live[id] = window.page
        tabs.front = id
        tabs.closeBlank()
        comeForward()
    }
    private func letGo(of window: SmallWindow) {
        small.removeAll { $0 === window }
        window.orderOut(nil)
    }

    /// Shows the browser in the main window. With a page, only if that is in a small one: what it opened is there.
    func comeForward(from page: BrowserTab? = nil) {
        if page != nil, small(of: page) == nil { return }
        if !app.workbench.inPlace { app.workbench.switchPlace() }
        view.window?.makeKeyAndOrderFront(nil)
    }
}
