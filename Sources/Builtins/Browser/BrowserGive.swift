// The user gives a page of their own to a chat, as it is, with the agent's logo in the page's bar, and takes it back.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

/// A page the user gave to a chat: this tab, on these sites, until the user takes it back, the tab closes or the chat
/// ends. It is kept nowhere, so once Kelp starts again the page is only the user's.
struct PageGrant: Equatable {
    let session: String
    /// The page's address when the user gave it, where Go Back goes when the tab's history leads to no given site.
    let address: URL
    var sites: [String]

    func covers(_ url: URL) -> Bool {
        guard let site = AgentSites.site(of: url.absoluteString) else { return false }
        return sites.contains { AgentSites.covers($0, site) }
    }
}

/// What a tab keeps for giving its page away.
@MainActor
@Observable
final class PageGiving {
    var grant: PageGrant?
    /// How many documents of other sites the tab showed while the agent had it.
    @ObservationIgnored var strays = 0
    /// Whether a chat had this page. Its scripts may still be in it, so Kelp fills in no saved password here.
    @ObservationIgnored var hadAgent = false
    /// Whether the recording under way is the agent's.
    @ObservationIgnored var records = false
    /// Whether the user is still signing in on the page with a password Kelp filled in: the chat gets it after that.
    var signingIn = false
    /// Follows the sign-in (`waitForSignIn`).
    @ObservationIgnored var waits: Task<Void, Error>?
    /// The site of the page where the tab keeps nothing, so the user can't be signed in there (`checkLogin`).
    @ObservationIgnored var signedOutOf: String?
    /// The agent's logo in the page's bar.
    let button = IconButton(nil, tip: "", target: nil, action: nil)
    /// The strip's other button, before the main one.
    let second = PointerButton()
}

extension BrowserTab {
    private struct GiveLook: Equatable {
        let icon: NSImage?, tip: String
    }

    /// Shows the logo in the bar while the page is one to give, in grey until an agent has it, and takes the page back
    /// once the chat that has it ended.
    func followGiving() {
        giving.button.isHidden = true
        guard !agent, previewFile == nil else { return }
        giving.button.onClick = { [weak self] in self?.showGiveMenu() }
        track(owner: self) { [weak self] in
            self?.giveLook
        } changed: { [weak self] look in
            guard let button = self?.giving.button else { return }
            button.isHidden = look == nil
            button.image = look?.icon
            button.toolTip = look?.tip
        }
        track(owner: self, now: false) { [weak self] in
            self?.givenChatEnded ?? false
        } changed: { [weak self] ended in
            if ended { self?.takeBack() }
        }
    }

    private var giveLook: GiveLook? {
        guard canGive else { return nil }
        if let given = giving.grant.flatMap({ app.session($0.session) }) {
            let name = app.catalog.name(given.agent)
            guard !giving.signingIn else {
                return GiveLook(
                    icon: app.catalog.greyIcon(given.agent, size: Metrics.appIcon), tip: Self.signingInWords(name))
            }
            return GiveLook(
                icon: app.catalog.icon(given.agent, size: Metrics.appIcon),
                tip: String(localized: "\(name) has this page"))
        }
        let likely = FileActions(app).agent()?.agent ?? app.catalog.defaultAgent
        return GiveLook(
            icon: app.catalog.greyIcon(likely, size: Metrics.appIcon),
            tip: String(localized: "Give This Page to an Agent"))
    }

    /// Whether this is a page of the user's on the web. An agent's own page and a local file are the agent's already.
    var canGive: Bool {
        !agent && previewFile == nil && page.url.flatMap { AgentSites.site(of: $0.absoluteString) } != nil
    }

    private var givenChatEnded: Bool {
        guard let grant = giving.grant else { return false }
        return app.session(grant.session).map { $0.status == .exited } ?? true
    }

    func showGiveMenu() { giving.button.popUpMenuBelow(giveMenu()) }

    /// The chats of the page's screen, with a mark at the one that has the page.
    func giveMenu() -> NSMenu {
        let menu = NSMenu(), grant = giving.grant
        menu.autoenablesItems = false
        let screen = app.workbench.place(of: self)?.workspace ?? app.workbench.workspaceId
        // An agent on a server would take the login off this Mac (kelpd refuses it one for the same reason).
        let onServer = AgentCatalog.host(app.worktree(screen)) != nil
        menu.addItem(
            .sectionHeader(
                title: grant == nil
                    ? String(localized: "Give this page to")
                    : giving.signingIn
                        ? Self.signingInWords(driverName(""))
                        : String(localized: "\(driverName("")) has this page")))
        let chats = FileActions(app).agents(in: screen)
        for chat in chats {
            let item = menu.add(app.catalog.displayName(chat)) { [weak self] in self?.give(to: chat.id) }
            item.show(app.catalog.icon(chat.agent))
            item.state = chat.id == grant?.session ? .on : .off
            item.isEnabled = !onServer
        }
        guard !onServer else {
            menu.addItem(.sectionHeader(title: String(localized: "On a server: your login stays here")))
            return menu
        }
        if !chats.isEmpty { menu.addItem(.separator()) }
        if grant == nil {
            let item = menu.add(String(localized: "New Chat with This Page")) { [weak self] in self?.giveToNewChat() }
            item.show(.symbol("plus"))
        } else {
            let title = giving.signingIn ? String(localized: "Cancel") : String(localized: "Take Back")
            menu.add(title) { [weak self] in self?.takeBack() }
        }
        return menu
    }

    private func giveToNewChat() {
        guard let url = page.url else { return }
        // The draft is typed by the new chat's launch, so it lands once the agent takes text.
        app.workbench.starter?.newAgent(prompt: Self.givenPrompt(url), draft: true) { [weak self] chat in
            self?.hand(to: chat.id)
            Task { await self?.bringForward(for: chat.id) }
        }
    }

    /// Gives the page to the chat, with the page's address in the chat's prompt for the user to go on from, and brings
    /// the chat to the front.
    func give(to session: String) {
        guard let url = page.url, giving.grant?.session != session else { return app.workbench.focus(session: session) }
        hand(to: session)
        Task {
            await app.call(SessionSend(id: session, text: Self.givenPrompt(url), enter: false))
            await bringForward(for: session)
        }
    }

    /// The user goes on in the chat, or first on the page while they still sign in there.
    private func bringForward(for session: String) async {
        if giving.signingIn, await signInShown() != nil {
            AgentPages.of(app).show(pageId)
        } else {
            app.workbench.focus(session: session)
        }
    }

    /// Says where the page is, without its title or its query: the site writes the title, and could slip words for the
    /// agent into the prompt.
    nonisolated static func givenPrompt(_ url: URL) -> String {
        var place = (url.host ?? "") + (url.port.map { ":\($0)" } ?? "")
        let path = url.path(percentEncoded: true)
        if path != "/" { place += path.prefix(200) }
        return "On my page \(place) (kelp browser): "
    }

    static func signingInWords(_ name: String) -> String {
        String(localized: "\(name) gets this page once you’re signed in")
    }

    /// Makes the page the chat's. While a password Kelp filled in is on it, the chat waits until the user is signed in.
    func hand(to session: String) {
        guard let url = page.url ?? URL(string: start), let site = AgentSites.site(of: url.absoluteString),
            let place = app.workbench.place(of: self)
        else { return }
        endDrive()   // what it kept was for the chat that had the page before
        AgentPages.of(app).forget(tab: place.tab)
        if loginSite != nil { hostChip.isHidden = true }
        loginSite = nil
        giving.grant = PageGrant(session: session, address: url, sites: [site])
        AgentPages.of(app).browsed[AgentPages.Scope(workspace: place.workspace, owner: session, subagent: nil)] =
            AgentPages.Visit(tab: place.tab, sharedSite: nil, given: true)
        if usedSavedPassword { waitForSignIn() } else { startDrive() }
    }

    /// Lists the page among the chat's.
    func listGiven() {
        guard let grant = giving.grant, let place = app.workbench.place(of: self) else { return }
        AgentPages.of(app).drives(
            pageId,
            AgentPages.Page(
                session: grant.session, subagent: nil, workspace: place.workspace, tab: place.tab, title: title,
                url: (page.url ?? grant.address).absoluteString,
                color: app.catalog.vivid(app.session(grant.session)?.agent), coming: giving.signingIn),
            handle: self)
    }

    /// Lets the chat that has the grant into the page.
    func startDrive() {
        guard let grant = giving.grant else { return }
        listGiven()
        watch().driver = grant.session
        showAgentBar()
    }

    /// The site where the chat may have the user's login with the page they gave. It is nil only where there can't be
    /// one.
    var givenLogin: String? {
        guard let grant = giving.grant else { return nil }
        let here = strayed == nil ? web.url.flatMap { AgentSites.site(of: $0.absoluteString) } : nil
        let site = here ?? grant.sites[0]
        return site == giving.signedOutOf ? nil : site
    }

    /// Looks whether the site of the given page keeps anything in this tab, and says so on the strip when that changed.
    /// Whether the user is signed in only the site knows, but without a cookie or a store of its own they can't be.
    @discardableResult
    func checkLogin() -> Task<Void, Never>? {
        guard giving.grant != nil, drive != nil, strayed == nil, !usedSavedPassword, let url = web.url,
            let site = AgentSites.site(of: url.absoluteString), let host = url.host, Self.isListed(host)
        else { return nil }
        let store = web.configuration.websiteDataStore
        return Task { [weak self] in
            let kept = await store.dataRecords(ofTypes: Self.loginKeepers)
            let out = kept.contains { host == $0.displayName || host.hasSuffix("." + $0.displayName) } ? nil : site
            guard let self, web.url == url, drive != nil, giving.signedOutOf != out else { return }
            giving.signedOutOf = out
            showAgentBar()
        }
    }

    /// Where a site can keep that the user is signed in.
    private static let loginKeepers: Set = [
        WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage,
        WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeWebSQLDatabases, WKWebsiteDataTypeFileSystem
    ]

    /// Whether WebKit lists what `host` keeps. It leaves out `mybox` and `app.localhost`, whatever they keep.
    private static func isListed(_ host: String) -> Bool {
        host == "localhost" || host.contains(".") && !host.hasSuffix(".localhost")
    }

    /// Ends the grant: the page is only the user's again.
    func takeBack() {
        guard let grant = giving.grant else { return }
        if let asked = drive?.asked {
            let question = UIBrowserAsk.rowQuestion(asked.text)
            Task { await app.call(SessionChoose(id: grant.session, answer: "deny", question: question)) }
        }
        giving.grant = nil
        giving.signingIn = false
        giving.waits?.cancel()
        if let place = app.workbench.place(of: self) { AgentPages.of(app).forget(tab: place.tab) }
        endDrive()
        showAgentBar()
        showConditions()
    }

    /// Lets go of what an agent left on the tab. A command that waits for the page goes on, and finds it gone.
    func endDrive() {
        AgentPages.of(app).closed(pageId)
        guard let old = drive else { return }
        if recording != nil, giving.records { saveRecording() }
        drive = nil
        old.takenOver = false
        giving.hadAgent = true
        web.configuration.userContentController.removeScriptMessageHandler(forName: "kelpWatch")
        stopWatchingUser()
        slowDown()
    }
}
