// Web pages in the main window: a half of it beside the chats (`Halves`), with the pages' tabs among the panels. A
// built-in brings them (the browser), and one key goes from one half to the other.
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// A web page that is one click away, by its site's icon.
package struct PageSite: Equatable {
    @_spi(Window) public let id: String, name: String, icon: NSImage, isOn: Bool
    package init(id: String, name: String, icon: NSImage, isOn: Bool) {
        (self.id, self.name, self.icon, self.isOn) = (id, name, icon, isOn)
    }
}

/// What a web page says, for a message that names it.
package struct PageText: Sendable, Equatable {
    /// The site's words, both; `note` tells an agent so, and whose view of the page it is.
    package let title: String, note: String, text: String
    package init(title: String, note: String, text: String) {
        (self.title, self.note, self.text) = (title, note, text)
    }
}

/// What pages side by side have of the window.
package struct PageRoom: Equatable, Sendable {
    /// How wide a folded page's strip is, and an open one at the least.
    package static let strip: CGFloat = 36, least: CGFloat = 300
    /// How many of their columns can stand open, and how far the wall is pulled into the first of those that do.
    package var open = Int.max, pull: CGFloat = 0
    /// The page in front has the window to itself (`Workbench.toggleZoom`).
    package var isZoomed = false
    package init() {}
}

/// What came of asking whether Kelp may quit. `notAsked`: nothing there would be lost.
package enum QuitAnswer { case notAsked, quit, stay }

/// What brings the web pages.
@MainActor
package protocol WindowPlace: AnyObject {
    /// The pages' half of the window.
    var view: NSView { get }
    /// What is in front there, which a tab's commands act on.
    var front: TabContent? { get }
    /// Whether a window of its own has the keys: the commands are for it then, whatever the main one shows.
    var hasKeys: Bool { get }
    /// Where a card over what is in front shows.
    var pane: NSView { get }
    /// The pinned pages and those used last, in their list's order: as many as there is room for.
    func sites(_ most: Int) -> [PageSite]
    /// The menu of one of its tabs.
    func menu(for tab: String) -> NSMenu?
    func focus()
    /// Asks what goes in a new tab.
    func newTab()
    /// Asks the same with a new chat first: what is typed is its task.
    func newChat()
    /// What a command of the shell's does in this half ("New Tab" for ⌘T), or nil when it does nothing here.
    func name(of command: String) -> String?
    func run(_ command: String)
    /// Its tabs for ⌃Tab, and when they were used last: the one in front, then the others from the last.
    var recent: [(id: String, name: String, site: String, icon: NSImage, at: Date)] { get }
    /// Brings one of them in front.
    func show(_ tab: String)
    /// The pages in sight and where in the window they stand, those that are strips too. The one in front comes first.
    var spots: [(id: String, place: NSRect)] { get }
    /// The same by a click on its site's icon: its page has the window to itself, or with `beside` it comes beside what
    /// is in sight.
    func choose(_ tab: String, beside: Bool)
    /// Opens a web page another app sent.
    func open(fromApp address: String)
    /// Shows a web page that a chat has a link to: in the user's tab that has it, or in a new one. Once that closes,
    /// the chat `session` is back. `alone`: it had the window to itself.
    func open(fromChat address: String, of session: String?, alone: Bool)
    /// The pages that are open, for a message to name.
    var named: [(title: String, address: String)] { get }
    /// What a page says: as the user has it open, or else as anybody sees it. nil when it can't be read.
    func read(_ address: String) async -> PageText?
    /// How a page looks, for a card by a link to it: as anybody sees it, on `ground` until it comes.
    func preview(_ url: URL, size: NSSize, ground: NSColor) -> NSView
    /// Goes to the words the address leads to, on the page in front.
    func goTo(words address: String)
    /// Opens it in a window of its own instead, when the user chose that. Returns whether it did.
    func openAlone(_ address: String) -> Bool
    /// The shell's tabs it holds: an unsaved file among them is saved before Kelp quits.
    var held: [TabContent] { get }
    /// Whether something there may be lost as Kelp quits, and the question about it.
    var losesByQuitting: Bool { get }
    func mayQuit() async -> QuitAnswer
    /// Its half went out of sight, or is back.
    func away(_ gone: Bool)
    /// Shows a page of the chats' tabs in place of the user's own tab, which is back with nil. `chat` opened it.
    func show(page: TabContent?, of chat: String?)
    /// How much of its first row's start and end the window's own buttons stand over.
    var clear: (start: CGFloat, end: CGFloat) { get set }
    /// How many pages show, in how many columns, and how much a note beside them takes. The window gives the pages
    /// their room by that; `Workbench.pagesChanged` asks again.
    var asks: (pages: Int, columns: Int, note: CGFloat) { get }
    var room: PageRoom { get set }
}

@MainActor
extension Workbench {
    /// Whether a page is in sight.
    package var inPlace: Bool { sight != .chats }

    /// Whether the chats are, or a group's own window has the keys.
    @_spi(Window) public var chatsInSight: Bool { sight != .web || inOwnWindow(workspaceId) }

    /// Whether a web page stands beside panes that Kelp put side by side, each of which would be too narrow there.
    /// Their tabs are in one pane then (`hasOnePane`), unless the user asked for all of them.
    func isTight(_ workspace: String) -> Bool { hasPageBeside(workspace) && layouts[workspace].manual != true }
    func hasOnePane(_ workspace: String) -> Bool { isTight(workspace) && layouts[workspace].allBesidePage != true }

    /// Whether what the user does now is for the page, not for the chats or a window of its own.
    package var placeInFront: Bool { (sight == .web || sight == .both && webHasKeys) && !hasOwnWindowInFront }
    /// Whether a window of its own has the keys: a file's, a server's, or a group's. Not the group on screen: with all
    /// of them in windows of their own, that stays the last one while the main window has the keys.
    var hasOwnWindowInFront: Bool {
        keyMini != nil || keyPageWindow != nil || inOwnWindow(window?.editors.current?.workspaceId)
    }

    /// Whether a command is for the page: it is in front, or a window of its own has the keys.
    package var placeHasKeys: Bool { place?.hasKeys == true || placeInFront }

    /// Makes what the address of one of the shell's tabs shows (a file), for the pages' half to show too.
    package func content(of uri: String) -> TabContent? { app.extensions.tabProvider(for: uri)?.make(uri) }

    /// What brings the pages, made when it's first needed. nil while its built-in is off.
    @discardableResult @_spi(Window) public func makePlace() -> WindowPlace? {
        if place == nil { place = app.extensions.all.place?() }
        return app.extensions.all.place == nil ? nil : place
    }

    /// Shows the window's halves as they were left.
    @_spi(Window) public func restoreHalves() { window?.restoreHalves() }

    /// Shows the chats, a page, or both.
    package func see(_ next: Sight) {
        guard next != sight || isZoomed else { return }
        guard let window, next == .chats || makePlace() != nil else { return NSSound.beep() }
        window.halves.endZoom()
        show(next, in: window)
    }

    /// Whether a page or the chats have the window to themselves for a time.
    @_spi(Window) public var isZoomed: Bool { window?.halves.zoom != nil }

    /// Leaves the page in front alone in the window, the lists out of its way, or the chats when the keys are
    /// there. The same again puts everything back, and so does anything else that comes in sight.
    package func toggleZoom() {
        if let zoom = window?.halves.zoom { return see(zoom.sight) }
        let isPage = placeInFront
        guard let window, isPage || sight == .both && !hasOwnWindowInFront else { return NSSound.beep() }
        window.halves.startZoom()
        show(isPage ? .web : .chats, in: window)
    }

    private func show(_ next: Sight, in window: any ShellWindow) {
        let wasAway = !inPlace
        if next != sight {
            sight = next
            changePanel()
        }
        if !inPlace { letGoOfPage() }   // it goes back to its pane
        window.show(next)
        if wasAway { bringPage() }   // before the user's own tab loads
        if next != .both { webHasKeys = next == .web }
        place?.away(next == .chats)
        app.publishUIState()
    }

    /// Alone, a page has its tabs beside it, open or closed as they were left there. The chats get back the panel they
    /// had, unless another one was opened beside the page. While the wall is still pulled, either may come back. One
    /// that is alone only for a time leaves the panel as it is.
    @_spi(Window) public func changePanel() {
        guard window?.halves.pulled == nil, !isZoomed else { return }
        if sight == .web, let tabs = app.extensions.all.panels.first(where: { $0.role == .pages }) {
            if panelOfChats == nil || hasOtherPanel {
                panelOfChats = [inspectorPanel] + (panelClosed ? ["closed"] : [])
            }
            (inspectorPanel, panelClosed) = (tabs.id, tabsClosed)
        } else if sight == .chats {
            if let had = panelOfChats, !hasOtherPanel { (inspectorPanel, panelClosed) = (had[0], had.count > 1) }
            panelOfChats = nil
        }
    }
    /// Whether a panel is chosen that isn't the pages' tabs.
    var hasOtherPanel: Bool {
        app.extensions.all.panels.contains { $0.id == inspectorPanel && $0.role != .pages }
    }

    /// The pages in sight are others now, or stand otherwise: they get their room at once, before anything is drawn.
    package func pagesChanged() { window?.followWall() }

    /// Brings a page in sight, with the keys in it. It has the window to itself, unless it stands beside the chats.
    package func showWeb() {
        if !inPlace { see(.web) }
        guard inPlace else { return }
        webHasKeys = true
        window?.window?.makeKeyAndOrderFront(nil)
        place?.focus()
    }

    /// Brings the chats in sight, with the keys in them. They have the window to themselves, unless they stand beside a
    /// page. Without `keys` those stay where they are.
    package func showChats(keys: Bool = true) {
        if sight == .web { see(.chats) }
        guard keys, webHasKeys else { return }
        webHasKeys = false
        // What is opened there now takes the keys by itself. When nothing did, the tab in front gets them.
        DispatchQueue.main.async { [weak self] in
            guard let self, !webHasKeys, window?.webHoldsKeys == true else { return }
            focusChats()
        }
    }
    /// The same for a tab of `workspace`, unless that has a window of its own.
    func showChats(of workspace: String?, keys: Bool = true) {
        if !inOwnWindow(workspace ?? workspaceId) { showChats(keys: keys) }
    }
    /// Gives the keys to what the chats' half shows.
    @_spi(Window) public func focusChats() { if page == nil { focusTab() } else { window?.editors.page?.focus() } }

    /// Goes from the chats to the page or back, also from a panel's list.
    package func switchPlace() {
        guard placeInFront else { return showWeb() }
        showChats()
        focusChats()
    }

    /// Opens a web page another app sent. While no built-in brings a browser it goes to another one: the Mac's own may
    /// be Kelp itself, which would be sent it again.
    @_spi(Window) public func open(fromApp address: String) {
        guard let place = makePlace() else { return URL(string: address).map(PreviewLinks.openInBrowser) ?? () }
        revealMain()
        if place.openAlone(address) { return }
        place.open(fromApp: address)
        showWeb()
        window?.window?.makeKeyAndOrderFront(nil)
    }

    /// The card a page stands on, as the chats' tabs stand on theirs.
    package func placeCard() -> Card {
        let card = Card()
        track(owner: card) { [app] in
            app.themes.look
        } changed: { [weak card] in
            card?.look = $0
        }
        return card
    }

    /// Whether the menu item of `command` can be chosen while the page has the keys; nil leaves it to the command.
    @_spi(Window) public func placeAllows(_ command: String) -> Bool? {
        guard placeInFront else { return nil }
        if place?.name(of: command) != nil { return true }
        if let edge = Self.arrows[command] { return way(toward: edge) != nil }
        // Save hands its key, ⌘S, on to the sidebar where nothing saves.
        if ["view.switchAppearance", "editor.save"].contains(command) { return nil }
        let chats = ["editor.", "view.", "terminal.", "markdown.", "files.", "scripts.", "git."]
        return chats.contains(where: command.hasPrefix) ? false : nil
    }

    private static let arrows: [String: NSRectEdge] = [
        "view.paneLeft": .minX, "view.paneRight": .maxX, "view.paneAbove": .maxY, "view.paneBelow": .minY
    ]
    /// ⌥⌘ with an arrow gives the keys to what stands on that side of what has them.
    @_spi(Window) public func go(toward edge: NSRectEdge) {
        if let way = way(toward: edge) { way() } else { NSSound.beep() }
    }
    /// The way to the nearest pane or page there, or round to the other end (`nearestPane`): the chats' panes and the
    /// pages beside them are one row. nil when there is none.
    private func way(toward edge: NSRectEdge) -> (() -> Void)? {
        var spots: [String: (place: NSRect, go: () -> Void)] = [:], here: String?
        if let area = editorInSight, !area.spots.isEmpty {
            for (pane, place) in area.spots {
                spots[pane] = (
                    place,
                    { [self] in
                        showChats()
                        area.layout.groups[pane]?.selectedTab.map { area.select($0.id) }
                    }
                )
            }
            here = area.layout.focusedGroup?.id
        } else if chatsInSight, let chats = window?.editors.view {   // a screen of its own, or a group with no tabs
            here = ""
            spots[""] = (
                chats.convert(chats.bounds, to: nil),
                { [self] in
                    showChats()
                    focusChats()
                }
            )
        }
        if inPlace, !hasOwnWindowInFront, let place {
            for (at, page) in place.spots.enumerated() {
                let key = "page " + page.id
                spots[key] = (
                    page.place,
                    { [self] in
                        place.show(page.id)
                        showWeb()
                    }
                )
                if at == 0, placeInFront { here = key }
            }
        }
        guard let from = here.flatMap({ spots.removeValue(forKey: $0) }) else { return nil }
        let next = WorkspaceLayout.nearestPane(from: from.place, among: spots.mapValues(\.place), toward: edge)
        return next.flatMap { spots[$0]?.go }
    }

    /// The button at the end of a half's bar. Beside the other half it is the panes' zoom button, and leaves its own
    /// alone in sight. Alone, it says what it puts beside it. It is there while a built-in brings pages.
    package func sightButton(over half: Sight) -> TextButton {
        let button = TextButton("", symbol: "rectangle.split.2x1") {}
        button.onClick = { [weak self] in
            guard let self else { return }
            see(sight == .both ? half : .both)
        }
        track(owner: button) { [weak self, app] in
            Values(
                self?.sight, app.extensions.all.place != nil, app.extensions.keyText("browser.both"),
                self?.place?.asks.pages)
        } changed: { [weak self, weak button] _ in
            if let self, let button { show(button, over: half) }
        }
        return button
    }
    private func show(_ button: TextButton, over half: Sight) {
        let brings = app.extensions.all.place != nil, isWeb = half == .web
        if !isWeb { button.isHidden = !brings }
        guard brings else { return see(.chats) }
        let words = sightWords(over: half), zooms = sight == .both
        button.title = zooms ? "" : words
        button.image = .symbol(
            zooms ? "arrow.up.left.and.arrow.down.right" : "rectangle.split.2x1", size: Metrics.iconSmall)
        button.restFill = zooms ? nil : .fillRest
        button.contentTintColor = zooms ? .secondaryLabelColor : nil
        button.setAccessibilityLabel(words)
        button.toolTip = zooms ? words : app.extensions.hint(words, "browser.both")
    }
    /// What that button, and the menu's item, does from there.
    @_spi(Window) public func sightWords(over half: Sight) -> String {
        guard sight == .both else {
            return half == .web ? String(localized: "With the Chat") : String(localized: "With a Page")
        }
        guard half == .web else { return String(localized: "Only the Chat") }
        return (place?.asks.pages ?? 1) > 1
            ? String(localized: "Only the Pages") : String(localized: "Only the Page")
    }

    /// Starts a chat on a project's own screen with its first prompt, and stays where the user is.
    package func startChatBehind(repo: String, prompt: String) async -> Session? {
        guard let kind = app.catalog.startable, let project = app.repo(repo),
            let screen = mainWorkspace(of: project, among: app.openWorkspaces)
                ?? app.openWorkspaces.first(where: { $0.repoId == repo })
        else {
            let name = app.projectName(repo) ?? ""
            Banner.show(String(localized: "Couldn’t start a chat in \(name)"), style: .error)
            return nil
        }
        var create = sized(SessionCreate(worktreeId: screen.id, agent: kind, prompt: prompt))
        create.kelpProfile = app.arrangement.chatProfile(in: screen.id)
        let chat = await app.call(create)
        if let chat { app.upsert(chat) }
        return chat
    }
}
