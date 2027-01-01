// Whether a page the user gave to a chat has their login with it, for the strip, the chat's row and the page's tab.
import Core
import CorePasswords
import KelpKit
import WebKit

extension BrowserTab {
    /// The sign-in the chat has with the page, once `checkLogin` found one for its site.
    var givenLogin: PageGiving.Login? {
        guard let grant = giving.grant else { return nil }
        let here = strayed == nil ? web.url.flatMap { AgentSites.site(of: $0.absoluteString) } : nil
        return giving.login.flatMap { $0.site == here ?? grant.sites[0] ? $0 : nil }
    }

    /// Looks whether Kelp saw the user sign in on the site of the given page, and says so on the strip.
    /// Limit: a sign-in without a password typed on the site (with Google, a passkey, a link in a mail) isn't seen, nor
    /// is one in a tab an agent has or had, where Kelp reads no password, nor a sign-out.
    @discardableResult
    func checkLogin() -> Task<Void, Never>? {
        guard giving.grant != nil, drive != nil, strayed == nil, let url = web.url,
            let site = AgentSites.site(of: url.absoluteString)
        else { return nil }
        let store = web.configuration.websiteDataStore
        return Task { [weak self] in
            let signIn = await Self.signIn(at: url, in: store)
            guard let self, web.url == url, drive != nil else { return }
            let found = signIn.map { PageGiving.Login(site: site, name: $0.name) }
            guard giving.login != found else { return }
            giving.login = found
            showAgentBar()
        }
    }

    /// The user's latest sign-in that holds at `url`, by what its site keeps in `store`.
    static func signIn(at url: URL, in store: WKWebsiteDataStore) async -> BrowserPasswords.SignIn? {
        guard let all = await signIns(in: store, { try await $0.signIns() }), !all.isEmpty else { return nil }
        return signIn(at: url, of: all, kept: await store.dataRecords(ofTypes: loginKeepers).map(\.displayName))
    }
    /// It is on the page's own site, or on another host of the same domain, as `accounts.shop.example` is for
    /// `shop.example`. None holds once the domain isn't among those that keep something any more.
    nonisolated static func signIn(at url: URL, of all: [BrowserPasswords.SignIn], kept: [String])
        -> BrowserPasswords.SignIn?
    {
        guard let origin = BrowserPasswords.origin(url), let host = url.host else { return nil }
        guard let domain = kept.first(where: { covers($0, host) }) else {
            return isListed(host) ? nil : all.first { $0.origin == origin }
        }
        return all.first { signIn in
            guard signIn.origin != origin else { return true }
            // Two ports of one host are two sites, as on localhost.
            return URL(string: signIn.origin)?.host.map { $0 != host && covers(domain, $0) } == true
        }
    }

    /// Reads or changes where Kelp saw the user sign in with `store`.
    @discardableResult
    static func signIns<T: Sendable>(
        in store: WKWebsiteDataStore, _ body: (BrowserPasswords) async throws -> T
    ) async -> T? {
        do { return try await body(BrowserPasswords(store: store.identifier)) } catch {
            return nil   // the Keychain is locked: the strip then says only who has the page
        }
    }

    /// Whether `host` is `domain` or in it, as WebKit names the domain of what it keeps.
    nonisolated static func covers(_ domain: String, _ host: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    /// Where a site can keep that the user is signed in.
    private static let loginKeepers: Set = [
        WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage,
        WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeWebSQLDatabases, WKWebsiteDataTypeFileSystem
    ]

    /// Whether WebKit lists what `host` keeps. It leaves out `mybox` and `app.localhost`, whatever they keep.
    private nonisolated static func isListed(_ host: String) -> Bool {
        host == "localhost" || host.contains(".") && !host.hasSuffix(".localhost")
    }
}
