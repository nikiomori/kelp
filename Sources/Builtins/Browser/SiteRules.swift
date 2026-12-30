// What a page gets before it loads, by its site: WebKit's protection from being told apart from other Macs, no sound
// until a click, and the encrypted version of an address first.
import Core
import Foundation
import KelpKit
import Network
import WebKit

/// What the site's card turns on and off.
enum SiteRule: CaseIterable {
    case tracking, sound
    var name: String {
        switch self {
        case .tracking: String(localized: "Tracking protection")
        case .sound: String(localized: "Sound by itself")
        }
    }
    var symbol: String { self == .tracking ? "shield" : "speaker.wave.2" }
    /// How it is until the user says otherwise for a site.
    var isUsual: Bool { self == .tracking }
    /// The sites where it is the other way.
    @MainActor fileprivate var others: SiteList { self == .tracking ? .tracking : .loud }

    /// WebKit's own word for it, and what it is told where the rule isn't as WebKit comes: `EnhancedTelemetry`, which
    /// Safari has on for every page (a drawn picture and a played sound read a little different each time, and the
    /// screen is as large as the window), and `AllowWithoutSound`.
    /// Limit: neither is public. Without them pages are as WebKit comes, and the card has no line for it.
    private var webKits: (key: String, value: Int) {
        self == .tracking ? ("networkConnectionIntegrityPolicy", 1 << 6) : ("autoplayPolicy", 2)
    }
    var works: Bool {
        let key = webKits.key
        return WKWebpagePreferences.instancesRespond(
            to: Selector(("_set\(key.prefix(1).uppercased())\(key.dropFirst()):")))
    }
    fileprivate func apply(_ on: Bool, to preferences: WKWebpagePreferences) {
        guard works, on == isUsual else { return }
        preferences.setValue(webKits.value, forKey: webKits.key)
    }
}

extension SiteList {
    /// Who may tell this Mac apart, and who may start with sound.
    static let tracking = SiteList(key: "browser.trackingSites"), loud = SiteList(key: "browser.soundSites")
}

extension BrowserTab {
    /// What the card has a line for. A private tab remembers nothing, and an agent changes nothing.
    var rules: [SiteRule] {
        isPrivate || agent || agentAnswers || listed == nil ? [] : SiteRule.allCases.filter(\.works)
    }

    func follows(_ rule: SiteRule) -> Bool { follows(rule, on: listed.map { [$0] } ?? []) }
    private func follows(_ rule: SiteRule, on sites: [String]) -> Bool {
        !isPrivate && sites.contains { rule.others.has($0, app) } ? !rule.isUsual : rule.isUsual
    }

    func set(_ rule: SiteRule, _ on: Bool) {
        guard !isPrivate, let site = listed, on != follows(rule) else { return }
        rule.others.set(site, on != rule.isUsual, app)
        // The page gets it as it loads. What was typed on it, or sent to it, isn't worth that, nor what plays now.
        if rule == .tracking || on, holds.typed.isEmpty, !holds.posted { web.reload() }
    }

    func setRules(for request: URLRequest, in preferences: WKWebpagePreferences) {
        asked.asWritten = nil
        guard let url = request.url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host
        else { return }
        var sites = [SiteList.name(scheme, host, url.port ?? 0)]
        // What a form sends goes as the page has it: sent once more as written, it could be a second order.
        if #available(macOS 15.2, *), request.httpMethod == "GET", Self.triesEncrypted(url) {
            preferences.preferredHTTPSNavigationPolicy = .automaticFallbackToHTTP
            asked.asWritten = url
            sites.append(host)
        }
        for rule in SiteRule.allCases { rule.apply(follows(rule, on: sites), to: preferences) }
    }
}

// MARK: the encrypted version first

extension BrowserTab {
    /// The sites that turned out to have no encrypted version, until Kelp quits: one that says nothing takes WebKit
    /// four seconds, which nobody should wait at every link.
    static var plain: Set<String> = []

    /// Whether the encrypted version of `url` is tried first. Not for a server on this Mac or on the network around it,
    /// nor for one with a port of its own, which speaks one way only.
    static func triesEncrypted(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", url.port == nil || url.port == 80, !isLocal(url),
            let host = url.host?.lowercased()
        else { return false }
        return host.contains(".") && !host.hasSuffix(".local") && IPv4Address(host) == nil && !plain.contains(host)
    }

    /// Notes that the address answered only as it was written.
    func came(from url: URL?) {
        guard let written = asked.asWritten else { return }
        asked.asWritten = nil
        if url?.scheme?.lowercased() == "http", let host = written.host { Self.plain.insert(host.lowercased()) }
    }

    /// Goes to the address as it was written where WebKit doesn't by itself, as behind a proxy that says no. With no
    /// network it is what failed, and what Reload goes to. Returns whether it goes there.
    func goesAsWritten(_ error: NSError) -> Bool {
        guard let written = asked.asWritten else { return false }
        asked.asWritten = nil
        guard failed?.scheme?.lowercased() == "https", failed?.host == written.host, let host = written.host else {
            return false
        }
        failed = written
        let nowhere = [NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed]
        guard !nowhere.contains(error.code) else { return false }
        Self.plain.insert(host.lowercased())
        asked.going = web.load(URLRequest(url: written))
        return true
    }

    /// Where what was typed leads once the address Kelp made of it failed: to the same site without https, which it may
    /// not have, or to a search for a name that is no site's. Never past a certificate that can't be checked.
    func meant(_ error: NSError) -> String? {
        guard let typed = asked.typed, error.domain == NSURLErrorDomain else { return nil }
        asked.typed = nil
        let made = BrowserWords.address(typed)
        // Another host's failure is of the one it was sent on to.
        guard made.hasPrefix("https://"), let host = failed?.host?.lowercased(),
            host == URL(string: made)?.host?.lowercased()
        else { return nil }
        switch error.code {
        case NSURLErrorSecureConnectionFailed, NSURLErrorCannotConnectToHost:
            Self.plain.insert(host)
            return "http://" + typed
        case NSURLErrorCannotFindHost where BrowserHistory.mayBeWords(typed):
            return Self.search(typed, with: app.settings[SettingKeys.search])
        default: return nil
        }
    }
}
