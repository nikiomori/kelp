import Core
import DesignKit
import Foundation
import KelpKit
import os

/// The pages the user visited in Kelp's browser tabs (an agent's pages aren't kept), newest first, for the address
/// bar's completion. Kept per Mac, in UserDefaults. Limit: the last 2000 addresses, matched from their start.
enum BrowserHistory {
    static let most = 2000
    struct Pages: Equatable, Sendable {
        /// The addresses, newest first.
        var urls: [String] = []
        /// The pages' names, by address.
        var titles: [String: String] = [:]
        /// When each page was last gone to, by address, in seconds since 2001.
        var times: [String: Double] = [:]
    }
    /// Held here, and written behind: UserDefaults takes 13 ms to be given 2000 pages, and each page gone to is news.
    /// Pages taken out are waited for, so they are gone from the disk too when Kelp says so.
    @MainActor static var pages = opened() {
        didSet {
            write(pages)
            if pages.urls.count < oldValue.urls.count { finish() }
        }
    }
    @MainActor static var urls: [String] { pages.urls }
    @MainActor static var titles: [String: String] { pages.titles }
    @MainActor static var times: [String: Double] { pages.times }

    /// A page's name without its site's at the end ("Whale - Wikipedia"), which the address and the icon say already.
    /// nil when it says nothing else.
    static func name(_ title: String, on site: String?) -> String? {
        func letters(_ text: some StringProtocol) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let host = letters(site ?? "")
        // "X" is x.com's name, and "com" isn't.
        let whole = Set((site ?? "").split(separator: ".").dropLast().map(letters))
        func isSites(_ part: some StringProtocol) -> Bool {
            whole.contains(letters(part)) || letters(part).count > 2 && host.contains(letters(part))
        }
        if isSites(title) { return nil }
        guard let end = title.firstMatch(of: siteAtEnd.regex), isSites(end.1),
            end.range.lowerBound > title.startIndex
        else { return title.isEmpty ? nil : title }
        return String(title[..<end.range.lowerBound])
    }
    private static let siteAtEnd = HeldRegex(#/\s+[-–—·|•/]\s+([^-–—·|•/]+)$/#)

    /// The day a page stands under, with its year once that is another. One whose time isn't known, as those of another
    /// browser's, is from before all of them.
    static func day(_ time: Double?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let time else { return String(localized: "Earlier") }
        let date = Date(timeIntervalSinceReferenceDate: time)
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today") }
        if let last = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: last) {
            return String(localized: "Yesterday")
        }
        let day = Date.FormatStyle(capitalizationContext: .beginningOfSentence).weekday(.wide).month(.wide).day()
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? day : day.year())
    }
    /// Forgets a page, with the places on it that were gone to: the list has them as one.
    @MainActor static func forget(_ address: String) {
        let titles = titles, gone = page(address, titles)
        let left = urls.filter { page($0, titles) != gone }, kept = Set(left)
        keep(left, titles.filter { kept.contains($0.key) })
    }

    @MainActor static func visited(_ url: URL, title: String? = nil) {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        let text = url.absoluteString, all = Array(([text] + urls.filter { $0 != text }).prefix(most))
        let kept = Set(all)
        var named = titles.filter { kept.contains($0.key) }
        if let title, !title.isEmpty { named[text] = String(title.prefix(200)) }
        keep(all, named, now: text)
    }
    @MainActor private static func keep(_ urls: [String], _ titles: [String: String], now: String? = nil) {
        let kept = Set(urls)
        var times = times.filter { kept.contains($0.key) }
        if let now { times[now] = Date.now.timeIntervalSinceReferenceDate }
        pages = Pages(urls: urls, titles: titles, times: times)
    }

    /// Adds what another browser went to, after the pages gone to here.
    @MainActor static func add(_ older: [BrowserImport.Link]) {
        let now = urls
        var known = Set(now), named = titles
        let new = older.filter { known.insert($0.address).inserted }.prefix(max(most - now.count, 0))
        for link in new where !link.title.isEmpty { named[link.address] = String(link.title.prefix(200)) }
        keep(now + new.map(\.address), named)
    }

    /// The pages once each, but for the one in front. One gone to again at another place on it (`#part`) is the same
    /// page while it has the same name.
    static func distinct(_ urls: [String], titles: [String: String], but front: String? = nil) -> [String] {
        var seen: Set<[Substring]> = front.map { [page($0, titles)] } ?? []
        return urls.filter { seen.insert(page($0, titles)).inserted }
    }
    private static func page(_ url: String, _ titles: [String: String]) -> [Substring] {
        [url.prefix { $0 != "#" }, (titles[url] ?? url)[...]]
    }
    /// The pages whose name or address has every word typed.
    static func having(_ typed: String, in urls: [String], titles: [String: String]) -> some Sequence<String> {
        let words = typed.lowercased().split(separator: " ")
        return urls.lazy.filter { url in
            let text = (bare(url) + " " + (titles[url] ?? "")).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// The visited pages whose name or address has every word typed, newest first; an address once, whatever its
    /// query.
    static func matches(_ typed: String, in urls: [String], titles: [String: String], most: Int) -> [String] {
        guard typed.contains(where: { $0 != " " }) else { return [] }
        var seen: Set<Substring> = [], found: [String] = []
        for url in having(typed, in: urls, titles: titles) {
            if seen.insert(url.prefix { $0 != "?" && $0 != "#" }).inserted { found.append(url) }
            if found.count == most { break }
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

    /// What was typed or pasted, on one line. An address that a mail broke into several lines is whole again: the first
    /// one begins it, and no other begins one of its own. Words have a space between them.
    static func oneLine(_ typed: String) -> String {
        let lines = typed.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return "" }
        let isBroken =
            first.contains("/") && isAddress(first) && !lines.contains(where: { $0.contains(" ") })
            && !lines.dropFirst().contains(where: { $0.contains("://") })
        return lines.joined(separator: isBroken ? "" : " ")
    }

    /// Whether what was typed is an address, not words to search for. A version (`2.0.1`, `v1.5`), a time or a ratio
    /// (`10:30`, `16:9`) and a mail address are words; a name with a "/" after it is a server's (`nas/`).
    static func isAddress(_ typed: String) -> Bool {
        if typed.contains("://") { return true }
        guard !typed.contains(" ") else { return false }
        let host = typed.prefix { !":/?#".contains($0) }
        if typed.hasPrefix("localhost") || typed.hasSuffix("/") && !host.isEmpty { return true }
        if host.count == typed.count {
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            if host.contains("@") || parts.last?.allSatisfy(\.isNumber) == true && !(parts.count == 4 && isIP(host)) {
                return false
            }
        } else if typed[host.endIndex] == ":", host.allSatisfy(\.isNumber) {
            return false
        }
        return typed.contains(".") || typed.first?.isNumber == true && typed.contains(":")
    }
    private static func isIP(_ host: Substring) -> Bool { host.split(separator: ".").allSatisfy { UInt8($0) != nil } }

    /// Whether an address that no site has may be words that only look like one (`node.js`): a name with one dot, whose
    /// ending isn't a country's or one of the common ones. A name of the user's own network isn't sent to a search
    /// engine.
    static func mayBeWords(_ typed: String) -> Bool {
        let parts = typed.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), !typed.contains(where: ":/?#@".contains),
            !ownNetwork.contains(String(parts[1]))
        else { return false }
        let whole = NSRange(typed.startIndex..., in: typed)
        return Logger.kelp("browser").attempt("looking for a site's name") {
            try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        }.map { $0.firstMatch(in: typed, range: whole)?.range != whole } ?? false
    }
    private static let ownNetwork: Set = [
        "local", "localhost", "localdomain", "lan", "home", "internal", "intranet", "corp", "private", "arpa", "test",
        "example", "invalid"
    ]

    /// An address as the browser shows it: without what every page has (https, www, the last "/") and in letters, not
    /// their codes. An http page keeps its scheme, which says it isn't secure, but for this Mac's own.
    static func shown(_ url: String) -> String {
        if url.hasPrefix("about:blank") { return "" }
        let onThisMac = URL(string: url).map(BrowserTab.isLocal) == true
        var text = url.hasPrefix("https://") || onThisMac ? bare(url) : url
        if text.hasSuffix("/"), bare(text).firstIndex(of: "/") == bare(text).indices.last {
            text.removeLast()
        }
        // Codes of spaces and of what doesn't show stay codes, so the address can't be made to look like another.
        guard let read = text.removingPercentEncoding,
            read.unicodeScalars.allSatisfy({ $0.properties.isAlphabetic || (0x21...0x7E).contains($0.value) })
        else { return text }
        return read
    }

    /// With the tabs and folders that were closed in every space: they are pages gone to as well. A page whose time
    /// isn't known, as one of another browser's, goes only with everything (`.distantPast`).
    /// Limit: a tab that is open keeps its Back list.
    @MainActor static func clear(since start: Date = .distantPast, in app: AppModel) {
        if start == .distantPast {
            clear()
        } else {
            let times = times, titles = titles
            let left = urls.filter { times[$0].map { $0 < start.timeIntervalSinceReferenceDate } ?? true }
            let kept = Set(left)
            keep(left, titles.filter { kept.contains($0.key) })
        }
        PageStates.of(app).forget(since: start)
        BrowserPlace.change(app) { all in
            for index in all.spaces.indices {
                all.spaces[index].tabs.closed.removeAll { $0.left ?? .distantPast >= start }
                all.spaces[index].tabs.closedFolders?.removeAll { $0.left >= start }
            }
            let pages = all.spaces.flatMap {
                $0.tabs.pages + $0.tabs.closed + ($0.tabs.closedFolders ?? []).flatMap(\.pages)
            }
            SiteIcons.of(app).keep(only: pages.flatMap { [$0.address, $0.pinnedAt ?? ""] } + urls)
        }
    }
    @MainActor static func clear() {
        pages = Pages()
    }

    static func bare(_ url: String) -> String {
        var rest = Substring(url)
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        if rest.hasPrefix("www.") { rest = rest.dropFirst(4) }
        return String(rest)
    }
}
