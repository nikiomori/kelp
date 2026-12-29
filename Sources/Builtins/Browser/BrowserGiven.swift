// What an agent can do on a page the user gave it, and what Kelp keeps from it: another site, and a typed password.
import AppKit
import Core
import KelpKit
import WebKit

extension BrowserTab {
    /// The site the given page went on to without being given, or nil while it is on a given one. The agent hears only
    /// this name. On its way elsewhere it is away already, and until it is back too: the last page is there still.
    var strayed: String? {
        guard let grant = giving.grant else { return nil }
        let places = [failed, committed, web.url].compactMap(\.self)
        let kelps = ["about", URL(string: Self.errorAddress)?.scheme]
        return places.first { !kelps.contains($0.scheme) && !grant.covers($0) }.map {
            AgentSites.site(of: $0.absoluteString) ?? $0.scheme ?? ""
        }
    }

    /// Go Back on the strip: the last page of this tab that is on a given site.
    func goBackToGiven() {
        guard let grant = giving.grant else { return }
        if let last = web.backForwardList.backList.last(where: { grant.covers($0.url) }) {
            web.go(to: last)
        } else {
            web.load(URLRequest(url: grant.address))
        }
    }

    /// Give This Too on the strip.
    func giveThisSiteToo() {
        guard let site = strayed, !site.isEmpty else { return }
        giving.grant?.sites.append(site)
        showAgentBar()
    }

    /// Runs `command` for the chat that has the page, or just runs it on any other page. While the page is on a site
    /// that wasn't given, the command waits, as it does while the user has the page. What a command brought is kept
    /// from the agent when the page was elsewhere meanwhile, or is the user's again.
    func onGiven(
        _ action: BrowserAction, _ args: JSONValue, _ command: () async throws -> JSONValue
    ) async throws -> JSONValue {
        guard let grant = giving.grant else { return try await command() }
        guard args["session"]?.string == grant.session else { throw BrowserRequests.noPage }
        if !giving.signingIn, await showsFilledPassword() { waitForSignIn() }
        // These two show the agent nothing of the page: a recording pauses meanwhile.
        if giving.signingIn || action != .ask && action != .record { try await onceOpen(action) }
        if action == .eval { try await refuseBesidePassword() }
        let strays = giving.strays
        let outcome: Result<JSONValue, Error>
        do { outcome = .success(try await command()) } catch { outcome = .failure(error) }
        if giving.grant?.session == grant.session, !giving.signingIn, await showsFilledPassword() { waitForSignIn() }
        guard giving.grant?.session == grant.session else { throw Self.takenBack }
        if giving.signingIn || action != .record && (strayed != nil || strays != giving.strays) {
            return try away(action)
        }
        return try outcome.get()
    }

    /// Why the page is closed to the chat that has it, in words for the agent. Nil while it is open.
    private var closedWords: String? {
        giving.signingIn && strayed == nil ? Self.signInWords : strayed.map(Self.awayWords)
    }

    private func onceOpen(_ action: BrowserAction) async throws {
        guard closedWords != nil else { return }
        let end = Date().addingTimeInterval(action == .info ? 0 : Self.handBackWait)
        while closedWords != nil, Date() < end { try await Task.sleep(for: .milliseconds(200)) }
        guard giving.grant != nil else { throw Self.takenBack }
        if let still = closedWords { throw RPCError.refused(still) }
        guard Self.looks.contains(action) else {
            throw RPCError.internalError(
                "The page was closed to you and can be used again: nothing was done. kelp browser snapshot to see it "
                    + "now, then run the command again")
        }
    }

    /// A script of the agent's could read a password that is in a field, and one that Kelp filled in also from the
    /// page's own variables, until another document comes.
    private func refuseBesidePassword() async throws {
        if try await run("return !!window.__kelpFilled") as? Bool == true {
            throw RPCError.refused(
                "The user signed in on this page, so your scripts don't run on it until it loads again: use snapshot, "
                    + "click and type.")
        }
        if try await run(Self.holdsPasswordJS) as? Bool == true {
            throw RPCError.refused(
                "A password is typed on this page, so your scripts don't run on it: use snapshot, click and type.")
        }
    }

    /// The answer of a command after which the page was on a site that wasn't given. An action was done, so it is
    /// answered, not failed, or the agent would do it again.
    private func away(_ action: BrowserAction) throws -> JSONValue {
        let words =
            closedWords
            ?? "The page was on another site meanwhile, and is back: kelp browser snapshot shows it."
        guard !Self.looks.contains(action) else { throw RPCError.refused(words) }
        return .object(["change": .string("the page moved on"), "page": .string(words)])
    }

    private static func awayWords(_ site: String) -> String {
        "The page went on to \(site), which the user hasn't given you, so you can't see it. Kelp asks them on the page: "
            + "kelp browser wait, until they give it to you or the page comes back."
    }

    private static let signInWords =
        "The user is signing in on this page, and you get it once they are in: kelp browser wait."

    static let takenBack = RPCError.refused(
        "The user took their page back: go on without it. kelp browser open <url> opens a page of your own.")

    /// Whether a password is typed in the page or in a frame of its site.
    /// Limit: not one the page shows as plain text ("Show password"), nor one in a closed shadow root.
    /// Limit: a script the agent ran before stays in the page until it loads again, and could read a password typed
    /// later.
    static let holdsPasswordJS = """
        const holds = root => [...root.querySelectorAll('*')].some(e => {
          if (e.localName === 'input') return e.type === 'password' && e.value !== '';
          if (e.shadowRoot && holds(e.shadowRoot)) return true;
          try { return !!e.contentDocument && holds(e.contentDocument); } catch { return false; }
        });
        return holds(document);
        """
}
