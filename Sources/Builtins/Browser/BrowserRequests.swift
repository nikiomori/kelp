import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// Runs an agent's `kelp browser` command in a page tab of the agent's workspace. That workspace needn't be on screen,
/// only loaded (shown lately), because its tabs live on while another workspace is shown.
@MainActor
struct BrowserRequests {
    let app: AppModel

    func browse(_ event: UIBrowserEvent) {
        Task {
            let reply: UIBrowserReply
            do { reply = UIBrowserReply(request: event.request, result: try await run(event)) } catch {
                reply = UIBrowserReply(request: event.request, error: AppModel.message(error))
            }
            _ = await app.quiet(reply)   // if the daemon went away, nobody is waiting for the reply
        }
    }

    func run(_ event: UIBrowserEvent) async throws -> JSONValue {
        guard let wid = event.worktreeId ?? app.workbench.workspaceId else {
            throw RPCError.invalidParams("No workspace to open a page in.")
        }
        let action = event.action
        let args = event.args ?? .object([:])
        let session = args["session"]?.string, subagent = args["subagent"]?.string
        let remote = args["remote"].map { $0 != .null } ?? false
        let owner = remote ? AgentPages.remotePrefix + (session ?? "user") : session ?? "user"
        let scope = AgentPages.Scope(workspace: wid, owner: owner, subagent: subagent)
        let pages = AgentPages.of(app), last = pages.browsed[scope]
        if let session, !remote, subagent == nil,
            let answer = try await onGiven(action, args, scope, session: session)
        {
            return answer
        }
        guard let tabs = app.workbench.loadedTabs(wid) else {
            throw RPCError.invalidParams("This workspace isn't open in Kelp's window: show it once, then try again.")
        }
        let page = Self.ownPage(tabs, session: owner, last: last)
        guard action == .open else {
            guard let page else { throw Self.noPage }
            if let site = last?.sharedSite, session != nil, !BrowserTab.allowsLogin(site, in: app) {
                pages.browsed[scope] = nil
                throw RPCError.refused("The user took back their login on \(site).")
            }
            return try await browse(page, in: wid, action, args)
        }

        guard let url = args["url"]?.string, !url.isEmpty else { throw RPCError.invalidParams("open needs url") }
        // kelpd alone says an open gets the user's login (`BrowserRelay.login`); it refused `--shared` without it.
        if let site = args["yourLogin"]?.string {
            // A command from outside Kelp's chats (a script, an agent in another terminal app) has no row to ask on:
            // a site not in the list is asked for here, as `--shared` always was.
            if session == nil, !BrowserTab.allowsLogin(site, in: app), await !Self.allowOutside(site) {
                throw RPCError.refused("The user didn't let this command use their login on \(site).")
            }
            return try await openWithLogin(site, url, scope, tabs, args)
        }
        guard args["shared"]?.bool != true else {
            throw RPCError.refused("The user didn't let you use their login there.")
        }

        let privatePage = last?.sharedSite == nil ? page : Self.ownPage(tabs, session: owner, last: nil)
        // Previews use their starting file. Native subagents use subpages of a private tab, which starts empty
        // if the parent hasn't opened a page yet. Host pages attach their network before loading an address.
        if let privatePage, subagent != nil || TabURI.scheme(url) != "preview" {
            pages.browsed[scope] = AgentPages.Visit(tab: privatePage.id, sharedSite: nil)
            return try await browse(privatePage, in: wid, .open, args)
        }
        let start = subagent != nil ? "" : remote ? "about:blank" : url
        guard let page = app.workbench.openPage(TabURI.agentPage(start, session: owner), for: session, in: wid)
        else { throw Self.noPage }
        pages.browsed[scope] = AgentPages.Visit(tab: page.id, sharedSite: nil)
        return try await browse(page, in: wid, remote || subagent != nil ? .open : .info, args)
    }

    /// Runs the action on the page the user gave this chat, or returns nil when it isn't about that page: the chat was
    /// on a page of its own last, or opens an address on another site than those given. Opening the address the page
    /// shows doesn't load it again, as what the user typed there would be lost.
    private func onGiven(
        _ action: BrowserAction, _ args: JSONValue, _ scope: AgentPages.Scope, session: String
    ) async throws -> JSONValue? {
        let pages = AgentPages.of(app), last = pages.browsed[scope]
        let url = args["url"]?.string ?? "", full = URL(string: url.contains("://") ? url : "https://" + url)
        guard action == .open || last?.given == true else { return nil }
        let given = pages.given(to: session, in: scope.workspace) { tab, page in
            guard action == .open else { return tab == last?.tab }
            return full.map { page.giving.grant?.covers($0) == true } ?? false
        }
        // A tab of the browser's own is on no screen.
        guard let given,
            given.page.home != nil
                ? given.page.tabId == given.tab
                : app.workbench.loadedTabs(scope.workspace)?.contains(where: { $0.id == given.tab }) == true
        else {
            guard action != .open else { return nil }
            pages.browsed[scope] = nil
            throw BrowserTab.takenBack
        }
        pages.browsed[scope] = AgentPages.Visit(tab: given.tab, sharedSite: nil, given: true)
        let shown = given.page.page.url?.absoluteString ?? ""
        let same = full?.query == nil && AgentPageCard.place(shown) == AgentPageCard.place(full?.absoluteString ?? "")
        return try await browse(
            given.page, tab: given.tab, in: scope.workspace, same || shown == url ? .info : action, args)
    }

    /// The keys of the UI state that keep which tab a chat uses for a site with the user's login (`openWithLogin`).
    static let loginKeys = "browserLogin/"

    /// Opens `url` with the user's login from Kelp's browser, in a page tab of the chat's own beside it: the one it
    /// used for `site` before, while that is still on the site. A subagent uses its chat's. Which tab that is lives in
    /// the daemon's UI state too, because a plain page's address can't name its chat, and after a restart the chat
    /// would otherwise open the site in one more tab.
    /// Limit: an entry stays after its tab closes (one short key per chat and site); the next open writes it over.
    private func openWithLogin(
        _ site: String, _ url: String, _ scope: AgentPages.Scope, _ tabs: [TabRef], _ args: JSONValue
    ) async throws -> JSONValue {
        let pages = AgentPages.of(app), wid = scope.workspace
        let chat = AgentPages.Scope(workspace: wid, owner: scope.owner, subagent: nil)
        let key = "\(Self.loginKeys)\(wid)/\(scope.owner)/\(site)"
        let known = app.uiState[key]?.string.map { AgentPages.Visit(tab: $0, sharedSite: site) }
        if let last = pages.browsed[chat] ?? known, last.sharedSite == site,
            let page = Self.ownPage(tabs, session: scope.owner, last: last),
            let tab = app.workbench.content(page, in: wid) as? BrowserTab, !tab.usedSavedPassword
        {
            pages.browsed[scope] = last
            return try await browse(page, in: wid, .open, args, login: site)
        }
        guard let page = app.workbench.openPage(url, for: args["session"]?.string, in: wid, reuse: false)
        else { throw Self.noPage }
        app.workbench.note(tab: page.id, openedBy: scope.owner, in: wid)   // its address doesn't name the chat
        pages.browsed[chat] = AgentPages.Visit(tab: page.id, sharedSite: site)
        pages.browsed[scope] = pages.browsed[chat]
        app.uiState[key] = .string(page.id)
        return try await browse(page, in: wid, .info, args, login: site)
    }

    private static func allowOutside(_ site: String) async -> Bool {
        await confirm(
            String(localized: "Let this command use your login on \(site)?"),
            detail: String(
                localized: "It comes from outside Kelp’s chats and can act as you on \(site) with your cookies."),
            action: String(localized: "Allow"), cancel: String(localized: "Don’t Allow"))
    }

    /// Runs the action on the page, building the page's tab first if it wasn't built yet.
    private func browse(
        _ page: TabRef, in wid: String, _ action: BrowserAction, _ args: JSONValue, login: String? = nil
    ) async throws -> JSONValue {
        guard let tab = app.workbench.content(page, in: wid) as? BrowserTab else {
            throw RPCError.invalidParams("That tab shows no page.")
        }
        if let login { tab.loginSite = login }
        return try await browse(tab, tab: page.id, in: wid, action, args)
    }

    private func browse(
        _ page: BrowserTab, tab: String, in wid: String, _ action: BrowserAction, _ args: JSONValue
    ) async throws -> JSONValue {
        // Add where the page is, for the marks it shows outside its tab (`AgentPages`).
        var args = args
        if case .object(var fields) = args {
            fields["tab"] = .string(tab)
            fields["workspace"] = .string(wid)
            args = .object(fields)
        }
        return try await page.browse(action, args)
    }

    static var noPage: RPCError {
        RPCError.invalidParams("No page of yours open in this workspace: kelp browser open <url> first.")
    }

    /// After restore, the tab's URI is the record of its owner. Shared and legacy tabs carry no such record.
    static func ownPage(_ tabs: [TabRef], session: String, last: AgentPages.Visit?) -> TabRef? {
        func owns(_ tab: TabRef) -> Bool { TabURI.agentPageSession(tab.uri) == session }
        if let last, let tab = tabs.first(where: { $0.id == last.tab }) {
            if let site = last.sharedSite {
                return AgentSites.site(of: TabURI.pageURL(tab.uri)).map { AgentSites.covers(site, $0) } == true
                    ? tab : nil
            }
            if owns(tab) { return tab }
        }
        return tabs.first { owns($0) && !TabURI.pageURL($0.uri).isEmpty } ?? tabs.first(where: owns)
    }
}
