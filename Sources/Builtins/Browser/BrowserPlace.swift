// The browser: web pages in the window's other half (`WindowPlace`), and their tabs, which belong to no project.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import WorkbenchKit

@MainActor @Observable
final class BrowserPlace: WindowPlace {
    @ObservationIgnored let app: AppModel
    @ObservationIgnored private(set) lazy var half = PlaceHalf(self)
    var view: NSView { half }
    var pane: NSView { pages }
    static let panel = "browser.tabs"
    @ObservationIgnored var clear: (start: CGFloat, end: CGFloat) = (0, 0) { didSet { half.needsLayout = true } }
    /// What the window gives the pages (BrowserPlace+Room.swift), and what was asked for last.
    @ObservationIgnored var room = PageRoom() { didSet { if room != oldValue { follow(from: oldValue) } } }
    /// What stands together while one page has the window to itself. nil: whatever comes next, in its place.
    @ObservationIgnored var zoomed: [String]?
    @ObservationIgnored var asked: (pages: Int, columns: Int, note: CGFloat) = (1, 1, 0)
    /// When tabs were used last since Kelp started, and a chat's page (`chatPage`), and the pages that stood open last.
    @ObservationIgnored var used: [String: Date] = [:]
    @ObservationIgnored var inSight: [BrowserTab] = []
    /// Read once the daemon's state is there, and kept there from then on.
    var all = PlaceSpaces() { didSet { if all != oldValue { changed(from: oldValue) } } }
    var tabs: PlaceTabs {
        get { all.tabs }
        set { all.tabs = newValue }
    }
    private(set) var restored = false
    /// The spaces that lock and were opened (SpaceLock.swift), and whether the Mac asks for its owner now.
    var unlocked: Set<String> = [] { didSet { if !unlocked.isEmpty { followMac() } } }
    @ObservationIgnored var unlocking = false
    @ObservationIgnored var followsMac = false
    /// While what changes is another Mac's change (SpaceSync.swift).
    @ObservationIgnored var takes = false
    /// The pages that are loaded, by tab id, and what opens those that sleep.
    var live: [String: BrowserTab] = [:]
    /// A chat's page in place of the user's own tab (ChatPage.swift).
    var guest: BrowserTab?
    /// The tabs picked in the list to act on together, by id (of those shown together, the first's). None, or several.
    var picked: Set<String> = []
    @ObservationIgnored var privateStore: WKWebsiteDataStore?
    @ObservationIgnored var asleep: [String: @MainActor () -> TabContent] = [:]
    @ObservationIgnored private weak var shown: BrowserTab?
    /// Whether the pages are out of sight, and only their list may be seen: the tab in front loads once they're back.
    @ObservationIgnored var isAway: Bool
    @ObservationIgnored let pages = PlacePane()
    @ObservationIgnored var command: PlaceCommand?
    /// The link's page being looked at over the one in front.
    @ObservationIgnored var glance: PlaceGlance?
    /// The windows of links from other apps.
    @ObservationIgnored var small: [SmallWindow] = []
    @ObservationIgnored private(set) lazy var side = PlaceSidebar(self)
    @ObservationIgnored private(set) lazy var beside = PlaceBeside(self)
    @ObservationIgnored private(set) lazy var lookIn = PlaceLookIn(self)
    @ObservationIgnored private(set) lazy var folders = LiveFolders(self)
    @ObservationIgnored private(set) lazy var feeds = FeedFolders(self)
    @ObservationIgnored private(set) lazy var given = ProjectPages(self)
    @ObservationIgnored var suggestions: AddressSuggestions?
    @ObservationIgnored var asking: NSPopover?

    private final class Opened { weak var place: BrowserPlace? }
    /// The browser, once it was opened. The shell's own way to it can't be reached from here.
    static func current(_ app: AppModel) -> BrowserPlace? { app.part { Opened() }.place }
    /// The one browser, made when a page or the list of tabs is first shown.
    static func made(_ app: AppModel) -> BrowserPlace {
        current(app) ?? BrowserPlace(app, away: !app.workbench.inPlace)
    }

    init(_ app: AppModel, away: Bool = false) {
        self.app = app
        isAway = away
        app.part { Opened() }.place = self
        pages.onPick = { [weak self] tab in   // not under a quick look, which lies over all of them
            if let self, glance == nil, let id = id(of: tab) { tabs.front = id }
        }
        pages.onUse = { [weak self] tab in self?.id(of: tab).map { self?.use($0) } }
        pages.onShare = { [weak self] in self?.tabs.share($0) }
        pages.strip = { [weak self] in self?.strip(for: $0) ?? NSView() }
        track(owner: self) {
            app.uiState.loaded
        } changed: { [weak self] in
            if $0 { self?.restore() }
        }
        track(owner: self) { [weak self] in
            self?.pagesHaveKeys ?? false
        } changed: { [weak self] in
            self?.pages.hasKeys = $0
        }
        track(owner: self, now: false) {
            app.workbench.webHasKeys
        } changed: { [weak self] in
            if $0, let self { use(shownTab ?? Self.chatPage) }
        }
        followStarts()
        track(owner: self, now: false) { [weak self] in
            self?.live.mapValues { [$0.uri, $0.page.title ?? ""] } ?? [:]
        } changed: { [weak self] in
            self?.follow($0)
        }
    }

    var front: TabContent? { smallWithKeys?.page ?? (beside.hasFocus ? beside.panel?.content : frontPage) }
    var frontPage: BrowserTab? { guest ?? tabs.front.flatMap { live[$0] } }
    /// Whether what the keys do is for the pages, as far as the window's halves say.
    private var pagesHaveKeys: Bool { app.workbench.sight != .both || app.workbench.webHasKeys }
    func focus() { (glance?.page ?? frontPage)?.focus() }

    // MARK: tabs

    func restore() {
        guard !restored else { return }
        var all = Self.taken(app).flatMap { $0.spaces.isEmpty ? nil : $0 } ?? PlaceSpaces()
        if all.space(all.current)?.locks == true { all.current = all.alwaysOpen }
        all.tabs.pages += tabs.pages   // opened before the state came
        for index in all.spaces.indices { all.spaces[index].tabs.tidy() }
        Self.fill(&all)
        restored = true
        self.all = all
        _ = (OtherMacs.of(app), given, PageStates.of(app).follow(self))
    }

    /// The space that shows has a tab, and one of its tabs is in front.
    private static func fill(_ all: inout PlaceSpaces) {
        if all.isPrivate, all.tabs.pages.isEmpty { all.remove(all.current) }   // its last tab closed
        if all.tabs.pages.isEmpty { all.tabs.open(PlaceTabs.blank) }
        if all.tabs[all.tabs.front] == nil { all.tabs.front = all.tabs.pages.first?.id }
    }

    private func changed(from old: PlaceSpaces) {
        guard restored else { return }
        var whole = all
        if isShut(whole.current) {   // it asks, and until then the one that showed stays
            unlock(whole.current)
            whole.current = whole.space(old.current) == nil || isShut(old.current) ? whole.alwaysOpen : old.current
        }
        Self.fill(&whole)
        if !takes {
            whole.note(since: old)
            // The user went to another tab; one that closed only gives its place to the next.
            let isOther = whole.current != old.current || whole.tabs.front != old.tabs.front
            if isOther, old.tabs.front.flatMap(whole.space(of:)) != nil { app.workbench.choseOwnTab() }
        }
        let here = Set(whole.pages.map(\.id))
        for id in old.pages.map(\.id).filter({ !here.contains($0) }) + whole.signedOut(since: old) { drop(id) }
        if whole != all {
            all = whole   // comes back here
            return
        }
        if privateStore != nil, !all.spaces.contains(where: { $0.isPrivate == true }) {
            privateStore = nil
            Downloads.of(app).forgetPrivate()
        }
        showFront()
        tidyPicks()
        Self.keep(all, app)
        forgetStates(since: old)
        OtherMacs.of(app).changed()
    }

    /// Shows the tab in front, whose page loads now if it hasn't.
    func showFront() {
        guard !isAway, let page = tabs[tabs.front] else { return }
        // Others in sight end it, and it comes back here.
        if room.isZoomed, let zoomed, zoomed != together { return app.workbench.toggleZoom() }
        zoomed = together
        let tab = guest ?? live[page.id] ?? made(page), split = row
        let all = split?.all.compactMap { tabs[$0] } ?? [page]
        // One that is back only because the chats went from a page of theirs isn't used by that.
        if tab !== shown, app.workbench.webHasKeys || guest == nil && shown?.home != nil {
            use(shownTab ?? Self.chatPage)
        }
        pages.show(
            guest.map { [$0] } ?? all.map { live[$0.id] ?? made($0) }, in: split, open: split.flatMap(opens), front: tab
        )
        for page in pages.pages { page.placeBar.stands(alone: room.isZoomed, inRow: all.count > 1) }
        half.needsLayout = true
        askRoom()   // after all is in its place, so it's laid out once
        followSight()
        guard tab !== shown else { return }
        shown = tab   // now: a quick look that stays as a tab comes back here
        for page in pages.pages { page.showButtons() }
        tab.pull.arrive()
        closeSuggestions()
        closeGlance()
        if view.window != nil, pagesHaveKeys { tab.focus() }
    }

    func id(of tab: BrowserTab) -> String? { live.first { $0.value === tab }?.key }
    /// The tabs with a page of theirs, awake or put to sleep where it was.
    var loaded: Set<String> { Set(live.keys).union(asleep.keys) }

    /// Keeps the tabs' addresses and names as their pages change them.
    private func follow(_ pages: [String: [String]]) {
        var all = all
        for (id, now) in pages where !now[0].isEmpty {
            guard let space = all.space(of: id),
                let index = all.spaces[space].tabs.pages.firstIndex(where: { $0.id == id })
            else { continue }
            let blank = now[0].hasPrefix(PlaceTabs.blank)
            all.spaces[space].tabs.pages[index].address = blank ? PlaceTabs.blank : now[0]
            if !blank, all.spaces[space].tabs.pages[index].group != nil {
                // A tab that waited empty in a folder is kept at its first page.
                all.spaces[space].tabs.pages[index].pinnedAt = all.spaces[space].tabs.pages[index].pinnedAt ?? now[0]
            }
            // A pull request's tab has its title, not all that the site puts around it.
            let page = all.spaces[space].tabs.pages[index], onPull = page.isOnPull(at: page.address)
            let title = onPull && !page.title.isEmpty ? folders.pull(page)?.title ?? page.title : now[1]
            all.spaces[space].tabs.pages[index].title = String(title.prefix(200))
        }
        self.all = all
    }

    /// Opens an address in a space, or without one named in that of the page it comes from, or else the one that shows.
    /// One that isn't the user's own doing (an extension's) never opens among the private ones.
    @discardableResult
    func open(
        _ address: String, from opener: BrowserTab? = nil, in named: String? = nil, inFront: Bool = true,
        inPrivate: Bool = true
    ) -> BrowserTab? {
        let from = named == nil ? opener.flatMap(id(of:)) : nil, space = named == nil ? self.space(of: opener) : nil
        let current = named ?? (inPrivate ? all.current : all.kept.current)
        let here = space ?? all.spaces.firstIndex { $0.id == current } ?? 0
        var next = all.spaces[here].tabs
        let id = next.open(address, from: from, inFront: inFront)
        if inFront, let from {
            next.swap(from, for: id)
            if from == tabs.front { zoomed = nil }
        }
        all.spaces[here].tabs = next
        if inFront, !inPrivate || named != nil || small(of: opener) != nil { all.current = all.spaces[here].id }
        if inFront { comeForward(from: opener) }
        if !inFront, live[id] == nil, let page = all.spaces[here].tabs[id] {   // it loads behind, hidden from the start
            PageSleep.of(app).moved(made(page), shown: false)
        }
        return live[id]
    }

    /// Opens an address in the same tab with a page made anew: an extension's own pages need one of its making, and no
    /// other page loads in that.
    func renew(_ tab: BrowserTab, at address: String) {
        guard let id = id(of: tab), let space = all.space(of: id),
            let index = all.spaces[space].tabs.pages.firstIndex(where: { $0.id == id })
        else { return }
        live[id] = nil
        all.spaces[space].tabs.pages[index].address = address
        showFront()
    }

    /// Makes a tab of the page looked at, as it is, in front or beside the one its link was on.
    func keep(_ page: BrowserTab, from front: String, beside: Bool) {
        let id = tabs.open(page.uri, from: front, inFront: false)
        live[id] = page
        if beside { return split(front, with: id) }
        var next = tabs
        next.swap(front, for: id)
        next.front = id
        zoomed = nil
        tabs = next
    }
    /// The tab Back goes to from the start of this one's own pages.
    func opener(of tab: BrowserTab) -> String? { tabs.opener(of: id(of: tab)) }

    /// Closes the tabs left unused. One whose page is loaded stays: it plays, or holds something typed.
    func closeUnused() {
        if restored { all.closeUnused(kept: Set(live.keys)) }
    }

    /// Brings back a closed tab, or the last ones closed together if none is named, with its page in sight.
    func reopen(_ id: String? = nil) {
        let left = tabs.front
        if let id { tabs.reopen(id) } else { tabs.reopen() }
        if tabs.front != left { app.workbench.showWeb() }   // a folder comes back to the list alone
    }

    /// Opens an address in a new tab, or in the one in front while it is still empty. A site with a space of its own
    /// opens there.
    func opens(_ address: String) {
        if ruled(address) == nil, tabs[tabs.front]?.address == PlaceTabs.blank { go(address) } else { follow(address) }
    }

    /// Lets go of a hidden page; its tab stays, and opens it as it was.
    func sleep(_ tab: BrowserTab) {
        // Those of the row in front keep going while one of them has the window to itself.
        guard let id = id(of: tab), view.window == nil || !(tabs.front.map(tabs.unit) ?? []).contains(id) else {
            return
        }
        asleep[id] = tab.waking()
        if tab === shown { shown = nil }
        tab.view.removeFromSuperview()
        live[id] = nil
    }

    // MARK: commands

    func name(of command: String) -> String? {
        if command.hasPrefix("editor.tab.") { return String(localized: "Tab \(command.suffix(1).description)") }
        if command.hasPrefix("workspace.select.") {
            guard let number = Int(command.suffix(1)), number <= all.spaces.count else { return nil }
            return all.spaces[number - 1].name
        }
        switch command {
        case "workspace.next": return String(localized: "Next Space")
        case "workspace.previous": return String(localized: "Previous Space")
        case "terminal.new", "browser.new": return String(localized: "New Tab")
        case "workspace.newGroup": return String(localized: "New Private Tab")
        case "editor.closeTab": return String(localized: "Close Tab")
        case "editor.reopenTab": return String(localized: "Reopen Closed Tab")
        case "editor.nextTab": return String(localized: "Next Tab")
        case "editor.previousTab": return String(localized: "Previous Tab")
        case "workspace.switch": return String(localized: "Recent Screens")
        case "editor.goToLine": return String(localized: "Open Location…")
        case "view.previousPane": return String(localized: "Back")
        case "view.nextPane": return String(localized: "Forward")
        case "terminal.quickLook": return String(localized: "History…")
        case "files.quickOpen": return String(localized: "Print Page…")
        case "scripts.run": return String(localized: "Reload Page")
        case "git.review": return String(localized: "Reload Ignoring Cache")   // ⇧⌘R, as in other browsers
        case "scripts.stop": return pageAtHand?.web.isLoading == true ? String(localized: "Stop Loading") : nil
        case "workspace.revealInFinder": return pageAtHand?.reader.name
        case "view.maximizePane": return smallWithKeys == nil ? PlaceBar.zoomName(room.isZoomed) : nil
        case "view.biggerText": return String(localized: "Zoom In")
        case "view.smallerText": return String(localized: "Zoom Out")
        case "view.defaultTextSize": return String(localized: "Actual Size")
        case "terminal.splitBeside" where guest != nil: return String(localized: "Keep in My Tabs")
        case "terminal.splitBeside":
            return tabs[tabs.front]?.pinned == true
                ? String(localized: "Unpin Tab") : String(localized: "Pin Tab")
        default: return nil
        }
    }

    func run(_ command: String) {
        // The line goes before anything else happens. Its own keys are for it, and ⌘W is for it alone.
        if self.command != nil, !["terminal.new", "browser.new", "terminal.quickLook"].contains(command) {
            closeCommand()
            if command == "editor.closeTab" { return }
        }
        if let window = smallWithKeys, command == "editor.closeTab" { return close(window) }
        if smallWithKeys != nil, !Self.ofPage.contains(command) { comeForward() }   // it's about the tabs
        if command.hasPrefix("editor.tab.") {
            tabs.choose(Int(command.suffix(1)) ?? 1)
            return app.workbench.choseOwnTab()
        }
        if command.hasPrefix("workspace.select."), let number = Int(command.suffix(1)), number <= all.spaces.count {
            all.current = all.spaces[number - 1].id
            return
        }
        let page = pageAtHand
        switch command {
        case "workspace.next": all.step(1, past: shut)
        case "workspace.previous": all.step(-1, past: shut)
        case "terminal.new", "browser.new": newTab()
        case "workspace.newGroup": newPrivateTab()
        case "editor.closeTab":
            if glance != nil {
                glance(goes: .close)
            } else if beside.hasFocus {
                closeBeside()
            } else if guest != nil {
                app.workbench.closeChatPage()
            } else if tabs.pages.count == 1, tabs.pages[0].address == PlaceTabs.blank, !all.isPrivate {
                app.workbench.see(.chats)   // there is nothing left to close
            } else {
                tabs.front.map(finish)
            }
        case "editor.reopenTab": if tabs.closedLast.isEmpty { NSSound.beep() } else { reopen() }
        // From a chat's page to the user's own tab first.
        case "editor.nextTab", "editor.previousTab":
            if guest != nil { app.workbench.choseOwnTab() } else { tabs.step(command == "editor.nextTab" ? 1 : -1) }
        case "workspace.switch": app.extensions.run("workspace.switch")
        case "editor.goToLine": page?.focusAddress()
        case "view.previousPane": page?.goBack()
        case "view.nextPane": page?.web.goForward()
        case "terminal.quickLook": showCommand(.history)
        case "files.quickOpen": page?.printPage()
        case "scripts.run": page?.reloadPage()
        case "git.review": page?.reloadPage(fromOrigin: true)
        case "scripts.stop": page?.web.stopLoading()
        case "workspace.revealInFinder": page?.reader.toggle()
        case "view.maximizePane": app.workbench.toggleZoom()
        case "view.biggerText": page?.zoom(1)
        case "view.smallerText": page?.zoom(-1)
        case "view.defaultTextSize": page?.zoom(0)
        case "terminal.splitBeside": if let guest { keep(guest) } else { tabs.front.map(togglePin) }
        default: break
        }
    }
}

extension BrowserTab {
    func focusAddress() {
        if emptyLine != nil { return focus() }
        view.window?.makeFirstResponder(address)
        address.selectText(nil)
    }
}
