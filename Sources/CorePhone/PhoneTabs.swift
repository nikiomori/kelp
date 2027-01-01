import Core
import Foundation

/// The browser's tabs as a paired phone shows them, read from what Kelp's window keeps (`StateKeys.browserSpaces`).
/// Private tabs are never kept there. A locked space stays on the Mac, open or not, and so does what a phone can't open
/// itself or mustn't know: what is no web page, a server on the Mac, and an address with a password in it.
public struct PhoneTabs: Codable, Equatable, Sendable {
    public struct Page: Codable, Equatable, Sendable {
        public var title: String, url: String
    }
    public struct Space: Codable, Equatable, Sendable {
        public var name: String
        /// The tabs that stay, pinned or in a folder, and the others.
        public var pinned: [Page], open: [Page]
    }
    public var spaces: [Space]

    /// Limit: this many tabs, and bytes of addresses, since a relay passes at most two megabytes. More would need pages
    /// of a list.
    static let most = 500, room = 1_000_000
    /// The longest address a phone may send: more than any site's sign-in makes.
    public static let longest = 65_536

    /// Throws when it isn't as the browser writes it, so nothing is shown rather than what might be locked.
    public init(_ kept: JSONValue) throws {
        struct Tab: Decodable {
            var address: String, title: String, name: String?, pinned: Bool, pinnedAt: String?
            var project: String?, seen: JSONValue?
        }
        struct Tabs: Decodable { var pages: [Tab] }
        struct Kept: Decodable { var name: String, isPrivate: Bool?, locks: Bool?, tabs: Tabs }
        struct All: Decodable { var spaces: [Kept] }
        var left = Self.most, room = Self.room
        spaces = try kept.decode(All.self).spaces.compactMap { space in
            guard space.isPrivate != true, space.locks != true else { return nil }
            // What a live folder lists (a pull request, an article) is a tab once it was opened.
            let tabs = space.tabs.pages.filter { $0.project == nil || $0.seen != nil }.compactMap { tab in
                let long = tab.address.utf8.count
                guard left > 0, long <= room, let url = Self.listed(tab.address) else { return nil as (Tab, URL)? }
                (left, room) = (left - 1, room - long)
                return (tab, url)
            }
            guard !tabs.isEmpty else { return nil }
            func pages(_ picked: (Tab) -> Bool) -> [Page] {
                tabs.filter { picked($0.0) }.map { tab, url in
                    let name = [tab.name, tab.title].compactMap(\.self).first { !$0.isEmpty }
                    return Page(title: String((name ?? url.host ?? "").prefix(200)), url: url.absoluteString)
                }
            }
            return Space(
                name: space.name, pinned: pages(\.pinned) + pages { !$0.pinned && $0.pinnedAt != nil },
                open: pages { !$0.pinned && $0.pinnedAt == nil })
        }
    }

    /// The address when it is a web page's, as what a phone sends has to be too.
    public static func web(_ address: String) -> URL? {
        guard let url = URL(string: address), url.host?.isEmpty == false,
            ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return url
    }
    /// The address when a phone may have it and can open it.
    private static func listed(_ address: String) -> URL? {
        guard let url = web(address), url.user == nil, url.password == nil,
            !BrowserWords.isLoopback(host: url.host)
        else { return nil }
        return url
    }
}
