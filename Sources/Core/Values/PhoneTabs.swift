import Foundation

/// The browser's tabs as a paired phone shows them, read from what Kelp's window keeps (`StateKeys.browserSpaces`).
/// Private tabs are never kept there. A locked space stays on the Mac, open or not, and so does what is no web page.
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

    /// Limit: this many tabs, since a relay passes at most two megabytes. More would need pages of a list.
    static let most = 500

    /// Throws when it isn't as the browser writes it, so nothing is shown rather than what might be locked.
    public init(_ kept: JSONValue) throws {
        struct Tab: Decodable {
            var address: String, title: String, name: String?, pinned: Bool, pinnedAt: String?
            var project: String?, seen: JSONValue?
        }
        struct Tabs: Decodable { var pages: [Tab] }
        struct Kept: Decodable { var name: String, isPrivate: Bool?, locks: Bool?, tabs: Tabs }
        struct All: Decodable { var spaces: [Kept] }
        var left = Self.most
        spaces = try kept.decode(All.self).spaces.compactMap { space in
            guard space.isPrivate != true, space.locks != true else { return nil }
            // What a live folder lists (a pull request, an article) is a tab once it was opened.
            let tabs = space.tabs.pages.filter { $0.project == nil || $0.seen != nil }
                .compactMap { tab in Self.web(tab.address).map { (tab, $0) } }.prefix(left)
            guard !tabs.isEmpty else { return nil }
            left -= tabs.count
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
        guard address.utf8.count <= 4096, let url = URL(string: address), url.host?.isEmpty == false,
            ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return url
    }
}
