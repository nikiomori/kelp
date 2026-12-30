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
class SmallWindow: NSWindow, NSWindowDelegate {
    let page: BrowserTab
    /// The space whose logins the page has.
    let space: String
    private weak var place: BrowserPlace?

    init(_ address: String, in place: BrowserPlace) {
        space = place.all.kept.current
        page = BrowserTab(uri: address, app: place.app, workspace: space, home: place)
        self.place = place
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        titlebarAppearsTransparent = true
        titleVisibility = .hidden   // the page's bar says it, in the same row
        backgroundColor = .outside
        contentMinSize = NSSize(width: 480, height: 320)
        delegate = self
        let room = NSView(frame: NSRect(origin: .zero, size: contentRect(forFrameRect: frame).size))
        page.view.translatesAutoresizingMaskIntoConstraints = true
        (page.view.frame, page.view.autoresizingMask) = (room.bounds, [.width, .height])
        room.addSubview(page.view)
        contentView = room
        page.placeBar.isAlone = true
        page.placeBar.room.start = (standardWindowButton(.zoomButton)?.frame.maxX ?? 0) + Metrics.gap
        page.placeBar.keep.toolTip = "⌘O"
        page.placeBar.keep.onClick = { [weak self] in self.map { $0.place?.keep($0) } }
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
        all.current = all.kept.current   // never the private one
        opens(address)
    }

    func open(fromChat address: String, of session: String?, alone: Bool) {
        let before = tabs[tabs.front].flatMap { alone || $0.address == PlaceTabs.blank ? nil : $0.id }
        if let tab = openPages.first(where: { $0.address == address.withoutWords }) {
            if command != nil { closeCommand() }
            closeGlance()
            bring(tab.id)
            goTo(words: address)
        } else {
            open(fromApp: address)
        }
        guard let session, let index = tabs.index(tabs.front) else { return }
        let was = tabs.pages[index].chat, stays = tabs.front == before   // it was in front already
        if !stays || was != nil {
            tabs.pages[index].chat = .init(session: session, before: stays ? was?.before : before)
        }
    }
    /// Shows the chat whose link brought a page that closes now, as the window was before it.
    func goBack(to chat: PlaceTabs.Chat) {
        if let before = chat.before, all.space(of: before) != nil { bring(before) } else { app.workbench.see(.chats) }
        app.workbench.focus(session: chat.session)
    }
    /// The page stays loaded as it is: WebKit only scrolls there.
    func goTo(words address: String) { if address != address.withoutWords { frontPage?.load(address) } }

    func small(of page: BrowserTab?) -> SmallWindow? { page.flatMap { page in small.first { $0.page === page } } }

    func close(_ window: SmallWindow) {
        Task {
            guard await window.page.close() else { return }
            window.page.asked.leaving.agreed = true
            letGo(of: window)
            window.page.web.loadHTMLString("", baseURL: nil)   // a download may keep the page, but not what it plays
        }
    }

    var hasKeys: Bool { smallWithKeys != nil || command != nil }
    /// The one the user types in now.
    /// A film that fills the screen has WebKit's own window, with the page in it.
    var smallWithKeys: SmallWindow? {
        small.first { $0.isKeyWindow || $0.page.web.window?.isKeyWindow == true }
    }
    /// The page the user is at: a small window's, one looked at, or the one in front.
    var pageAtHand: BrowserTab? { smallWithKeys?.page ?? glance?.page ?? frontPage }
    /// The commands that are for that page. The others are for the tabs.
    static let ofPage: Set = [
        "editor.goToLine", "view.previousPane", "view.nextPane", "files.quickOpen", "scripts.run", "scripts.stop",
        "git.review",
        "view.biggerText", "view.smallerText", "view.defaultTextSize", "workspace.revealInFinder"
    ]
    /// The space a page is in: its tab's, or the one whose logins a small window has.
    func space(of page: BrowserTab?) -> Int? {
        if let window = small(of: page) { return all.spaces.firstIndex { $0.id == window.space } }
        return page.flatMap(id(of:)).flatMap(all.space(of:))
    }

    /// Makes a tab of the window's page in front, as it is while some space has the logins it has.
    func keep(_ window: SmallWindow) {
        all.current = adopt(window, in: [all.kept.current, window.space])
        comeForward()
    }
    /// Makes a tab of it in the first of `spaces` that has the logins it has, or else opens its address in the first.
    @discardableResult
    func adopt(_ window: SmallWindow, in spaces: [String]) -> String {
        let page = window.page, store = page.web.configuration.websiteDataStore.identifier
        page.view.removeFromSuperview()
        (page.placeBar.isAlone, page.placeBar.room) = (false, (0, 0))
        letGo(of: window)
        let own = store?.uuidString == window.space ? store : nil
        let fits = spaces.first { all.space($0) != nil && all.logins(of: $0) == own }, there = fits ?? spaces[0]
        var id = ""
        all.change(there) { id = $0.tabs.open(page.uri, inFront: false) }
        if fits == nil {
            page.asked.leaving.agreed = true
            page.web.loadHTMLString("", baseURL: nil)
        } else {
            live[id] = page
        }
        all.change(there) {
            $0.tabs.front = id
            $0.tabs.closeBlank()
        }
        return there
    }
    private func letGo(of window: SmallWindow) {
        small.removeAll { $0 === window }
        window.orderOut(nil)
    }

    /// Shows the browser in the main window. With a page, only if that is in a small one: what it opened is there.
    func comeForward(from page: BrowserTab? = nil) {
        if page != nil, small(of: page) == nil { return }
        app.workbench.showWeb()
    }
}
