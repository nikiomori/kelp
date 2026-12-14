import Agents
import Core
import Foundation

/// Whether an agent's `kelp browser open` gets the user's login from Kelp's browser. kelpd decides it, never the
/// caller: the app opens a page with the user's cookies only for the `yourLogin` field set here.
extension BrowserRelay {
    /// Returns the site of an `open` that gets the user's login, or nil for a page of the agent's own. A site the user
    /// allowed (`AgentSites`) gets it at once. `--shared` for any other asks on the agent's row, and Allow adds the
    /// site for every agent. The user's own command (not an agent's) gets it when it says `--shared`.
    func login(_ fields: [String: JSONValue], driver: Driver, asker: pid_t?) async throws -> JSONValue? {
        let shared = fields["shared"]?.bool == true
        guard let site = fields["url"]?.string.flatMap(AgentSites.site(of:)) else {
            if shared { throw RPCError.invalidParams("open --shared needs an HTTP or HTTPS site.") }
            return nil
        }
        if HostBrowser.page != nil {
            guard !shared else {
                throw RPCError.refused("Your login stays on this Mac: pages from an ssh host can't use it.")
            }
            return nil
        }
        let list = settings.store[SettingKeys.agentSites]
        if let allowed = AgentSites.allowed(site, in: AgentSites.entries(list)) { return .string(allowed) }
        guard shared else { return nil }
        guard let session = driver.session else { return .string(site) }
        guard let ls = asks.existing(session) else {
            throw RPCError.refused("open --shared runs in a session of Kelp's: its row asks the user.")
        }
        let home = settings.store.url.deletingLastPathComponent()   // the agents of this home, the user's own too
        let agent = AgentManifest.load(dir: Paths.agents(in: home)).first { $0.id == ls.snapshot.agent }?.name
        let question = AgentSites.question(agent: agent ?? "the agent", site: site)
        try await ask(ls, question, run: AgentSites.run(site), to: "use their login on \(site)", asker: asker)
        let chat = ls.snapshot.displayTitle   // added to the list on disk: the user may have changed it meanwhile
        _ = try settings.store.update(SettingKeys.agentSites.key) {
            .array(AgentSites.adding(site, chat: chat, to: SettingKeys.agentSites.read($0)))
        }
        settings.changedBeforeReply()   // the app hears the site is allowed before it opens the page
        return .string(site)
    }

    /// Asks on the agent's row whether it may do `what`, and throws unless the user allowed it. After a Deny, or no
    /// answer, it isn't asked again until the agent's turn ends.
    private func ask(_ session: LiveSession, _ question: String, run: String, to what: String, asker: pid_t?)
        async throws
    {
        let id = session.snapshot.id, denials = asks.permissions.deniedLogins
        let denied = RPCError.refused("The user didn't let you \(what): go on without it.")
        guard denials.withLock({ $0[id]?.contains(run) != true }) else { throw denied }
        let answer = await asks.permissions.waitForKelp(
            session, question: question, within: UIBrowserAsk.wait, asker: asker, run: run)
        guard answer != "allow" else { return }
        // A command cut short (a tool's time limit) didn't hear a Deny: the chat may ask again.
        guard answer != PermissionWaits.askerGone else {
            throw RPCError.refused("Your command ended before the user answered whether you may \(what): ask again.")
        }
        _ = denials.withLock { $0[id, default: []].insert(run) }
        guard answer == "deny" else {
            throw RPCError.refused(
                "Nobody answered whether you may \(what): ask them in your chat, or go on without it.")
        }
        throw denied
    }

    /// Saved passwords are for a chat of Kelp's on this Mac: its row is where the user is asked.
    func mayUsePasswords(_ driver: Driver) throws {
        guard HostBrowser.page == nil else {
            throw RPCError.refused("Saved passwords stay on this Mac: pages from an ssh host can't use them.")
        }
        guard driver.session != nil else {
            throw RPCError.refused("kelp browser login and signup run in a chat of Kelp's: its row asks the user.")
        }
    }

    /// Asks on the agent's row for the password the app named (`ask`: its site and user). The app keeps an Allow with
    /// the password, for every agent.
    func askForPassword(_ ask: JSONValue, driver: Driver, asker: pid_t?) async throws {
        guard let session = driver.session.flatMap(asks.existing), let site = ask["site"]?.string,
            let user = ask["user"]?.string
        else { throw RPCError.refused("kelp browser login runs in a session of Kelp's: its row asks the user.") }
        let question = PasswordAsk.question(site: site, user: user)
        try await self.ask(
            session, question, run: PasswordAsk.run(question), to: "sign in to \(site) as \(user)", asker: asker)
    }
}
