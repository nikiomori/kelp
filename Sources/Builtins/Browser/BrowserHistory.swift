import DesignKit
import Foundation

/// The pages the user visited in Kelp's browser tabs (an agent's pages aren't kept), newest first, for the address
/// bar's completion. Kept per Mac, in UserDefaults. Limit: the last 2000 addresses, matched from their start.
enum BrowserHistory {
    static let most = 2000
    static let key = "browser.history"
    @MainActor static var urls: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    /// The pages' names, by address.
    static let titlesKey = "browser.historyTitles"
    @MainActor static var titles: [String: String] {
        UserDefaults.standard.dictionary(forKey: titlesKey) as? [String: String] ?? [:]
    }

    @MainActor static func visited(_ url: URL, title: String? = nil) {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        let text = url.absoluteString, all = Array(([text] + urls.filter { $0 != text }).prefix(most))
        let kept = Set(all)
        var named = titles.filter { kept.contains($0.key) }
        if let title, !title.isEmpty { named[text] = String(title.prefix(200)) }
        keep(all, named)
    }
    @MainActor private static func keep(_ urls: [String], _ titles: [String: String]) {
        UserDefaults.standard.set(urls, forKey: key)
        UserDefaults.standard.set(titles, forKey: titlesKey)
    }

    /// Adds what another browser went to, after the pages gone to here.
    @MainActor static func add(_ older: [BrowserImport.Link]) {
        let now = urls
        var known = Set(now), named = titles
        let new = older.filter { known.insert($0.address).inserted }.prefix(max(most - now.count, 0))
        for link in new where !link.title.isEmpty { named[link.address] = String(link.title.prefix(200)) }
        keep(now + new.map(\.address), named)
    }

    /// The visited pages whose name or address has every word typed, newest first; an address once, whatever its
    /// query.
    static func matches(_ typed: String, in urls: [String], titles: [String: String], most: Int) -> [String] {
        let words = typed.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        var seen: Set<Substring> = [], found: [String] = []
        for url in urls where found.count < most {
            let text = (bare(url) + " " + (titles[url] ?? "")).lowercased()
            if words.allSatisfy({ text.contains($0) }), seen.insert(url.prefix { $0 != "?" && $0 != "#" }).inserted {
                found.append(url)
            }
        }
        return found
    }

    /// Returns what completes `typed`: the rest of the newest address that starts with it, as the bar shows it (no
    /// scheme or www. unless typed). While no "/" is typed, it completes only up to the end of the site, as Safari
    /// does, so "git" gives "hub.com".
    static func completion(_ typed: String, in urls: [String]) -> String? {
        let want = typed.lowercased()
        guard want.count >= 2, !want.contains(" ") else { return nil }
        for url in urls {
            var shown = want.contains("://") ? url : bare(url)
            guard shown.lowercased().hasPrefix(want) else { continue }
            let path = shown.range(of: "://")?.upperBound ?? shown.startIndex
            if !bare(want).contains("/"), let slash = shown[path...].firstIndex(of: "/") {
                shown = String(shown[..<slash])
            }
            return shown.count > typed.count ? String(shown.dropFirst(typed.count)) : nil
        }
        return nil
    }
    @MainActor static func completion(_ typed: String) -> String? { completion(typed, in: urls) }

    /// Returns `text` with the scheme (and www.) it was visited with, when `text` is an address completed from the
    /// history without one, so a site served over http stays http. Otherwise it returns `text` as typed.
    static func address(for text: String, in urls: [String]) -> String {
        guard !text.contains("://"),
            let url = urls.first(where: { bare($0) == text || bare($0).hasPrefix(text + "/") }),
            let scheme = url.range(of: "://")
        else { return text }
        let www = url[scheme.upperBound...].hasPrefix("www.") ? "www." : ""
        return url[..<scheme.upperBound] + www + text
    }
    @MainActor static func address(for text: String) -> String { address(for: text, in: urls) }

    /// Whether what was typed is an address, not words to search for.
    static func isAddress(_ typed: String) -> Bool {
        if typed.contains("://") { return true }
        guard !typed.contains(" ") else { return false }
        return typed.contains(".") || typed.hasPrefix("localhost")
            || typed.first?.isNumber == true && typed.contains(":")
    }

    /// An address as the browser shows it: without what every page has (https, www, the last "/") and in letters, not
    /// their codes. An http page keeps its scheme, which says it isn't secure.
    static func shown(_ url: String) -> String {
        if url.hasPrefix("about:blank") { return "" }
        var text = url.hasPrefix("https://") ? bare(url) : url
        if text.hasSuffix("/"), bare(text).firstIndex(of: "/") == bare(text).indices.last {
            text.removeLast()
        }
        // Codes of spaces and of what doesn't show stay codes, so the address can't be made to look like another.
        guard let read = text.removingPercentEncoding,
            read.unicodeScalars.allSatisfy({ $0.properties.isAlphabetic || (0x21...0x7E).contains($0.value) })
        else { return text }
        return read
    }

    @MainActor static func askToClear() async {
        let sure = await confirm(
            String(localized: "Clear the browser’s history?"),
            detail: String(localized: "Open tabs, passwords and logins stay."),
            action: String(localized: "Clear"), destructive: true)
        if sure { clear() }
    }
    @MainActor static func clear() {
        for key in [key, titlesKey] { UserDefaults.standard.removeObject(forKey: key) }
    }

    static func bare(_ url: String) -> String {
        var rest = Substring(url)
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        if rest.hasPrefix("www.") { rest = rest.dropFirst(4) }
        return String(rest)
    }
}
