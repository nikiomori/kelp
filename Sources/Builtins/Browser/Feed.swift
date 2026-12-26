// A site's news, as its feed has them: RSS or Atom.
import Core
import Foundation

struct Feed: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        let address: String, title: String
        var date: Date?
    }
    var title = "", items: [Item] = []

    /// What a folder is filled from: a feed's address, how many of the newest it shows, and those the user closed.
    struct Source: Codable, Equatable {
        var url: String
        var most: Int?
        var gone: [String]?
        static let usual = 10, choices = [5, 10, 25]
        /// More than a feed holds: one that is short for once doesn't bring back what was closed.
        static let mostGone = 500
    }
    struct Problem: LocalizedError { let errorDescription: String? }

    /// Reads a feed; nil when it isn't one, as a site's error page.
    static func read(_ data: Data, at address: URL) -> Feed? {
        let reader = Reader(address), parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        guard reader.isFeed else { return nil }
        var feed = reader.feed
        let dates = feed.items.compactMap(\.date)   // some have the oldest first
        if dates.count == feed.items.count, dates != dates.sorted(by: >) {
            feed.items.sort { $0.date ?? .distantPast > $1.date ?? .distantPast }
        }
        return feed
    }

    /// The feed a site's page names in its head.
    static func link(in page: String, at address: URL) -> URL? {
        for tag in page.matches(of: #/<link\b[^>]*>/#.ignoresCase()) {
            let tag = String(tag.output)
            guard tag.firstMatch(of: #/application/(rss|atom)\+xml/#.ignoresCase()) != nil,
                let found = tag.firstMatch(of: #/\shref\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))/#.ignoresCase()),
                let to = (found.1 ?? found.2 ?? found.3).map({ $0.replacingOccurrences(of: "&amp;", with: "&") })
            else { continue }
            if let url = web(to, at: address) { return url }
        }
        return nil
    }
    fileprivate static func web(_ address: String, at page: URL) -> URL? {
        let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: page)?.absoluteURL
        return ["http", "https"].contains(url?.scheme?.lowercased()) ? url : nil
    }

    /// The feed at an address, or the one named by the page there or by its site's first page. Says where it is.
    @MainActor static func find(_ address: String) async throws -> (url: String, feed: Feed) {
        guard let url = URL(string: address.contains("://") ? address : "https://" + address), url.host != nil else {
            throw none(address)
        }
        let (data, place) = try await fetch(url)
        if let feed = read(data, at: place) { return (url.absoluteString, feed) }
        var link = link(in: String(decoding: data, as: UTF8.self), at: place)
        if link == nil, let first = URL(string: "/", relativeTo: place)?.absoluteURL, first != place {
            let (data, place) = try await fetch(first)
            link = Self.link(in: String(decoding: data, as: UTF8.self), at: place)
        }
        guard let link else { throw none(address) }
        let (more, there) = try await fetch(link)
        guard let feed = read(more, at: there) else { throw none(address) }
        return (link.absoluteString, feed)
    }
    private static func none(_ address: String) -> Problem {
        let shown = BrowserHistory.shown(address)
        return Problem(errorDescription: String(localized: "There is no feed at “\(shown)”."))
    }

    /// Takes a page or a feed without the user's cookies, and says where it was in the end. Tests have their own.
    @MainActor static var fetch: @MainActor (URL) async throws -> (Data, URL) = { url in
        var request = SearchSuggestions.request(url)
        request.timeoutInterval = 20
        let (data, answer) = try await URLSession.cookieless.data(for: request)
        if let status = (answer as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw Problem(errorDescription: String(localized: "The site answered with error \(status)."))
        }
        return (data, answer.url ?? url)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private let place: URL
        private var path: [String] = [], words = "", name = "", link = "", date: Date?
        private(set) var feed = Feed(), isFeed = false
        init(_ place: URL) { self.place = place }

        private var inItem: Bool { path.last == "item" || path.last == "entry" }
        func parser(
            _ parser: XMLParser, didStartElement tag: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if path.isEmpty { isFeed = ["rss", "feed", "rdf:RDF"].contains(tag) }
            // Atom's address is an attribute, and one that isn't of the article itself says what it is of.
            if tag == "link", inItem, link.isEmpty, let to = attributes["href"],
                attributes["rel"] ?? "alternate" == "alternate"
            {
                link = to
            }
            path.append(tag)
            if tag == "title" || tag == "link" || Self.dates.contains(tag) { words = "" }
            if ["item", "entry"].contains(tag) { (name, link, date) = ("", "", nil) }
        }
        func parser(_ parser: XMLParser, foundCharacters text: String) { words += text }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { words += String(decoding: data, as: UTF8.self) }
        func parser(_ parser: XMLParser, didEndElement tag: String, namespaceURI: String?, qualifiedName: String?) {
            path.removeLast()
            switch tag {
            case "title" where inItem: name = Self.plain(words)
            case "title" where ["channel", "feed"].contains(path.last) && feed.title.isEmpty:
                feed.title = Self.plain(words)
            case "link" where inItem && link.isEmpty: link = words
            case _ where inItem && Self.dates.contains(tag): date = date ?? Self.date(words)
            case "item", "entry":
                guard let url = Feed.web(link, at: place)?.absoluteString, !link.isEmpty,
                    !feed.items.contains(where: { $0.address == url })
                else { return }
                feed.items.append(Item(address: url, title: name, date: date))
            default: break
            }
        }
        /// When an article came out: RSS has it as mail does, Atom and RDF as ISO 8601.
        private static let dates = ["pubDate", "published", "updated", "dc:date"]
        private static func date(_ text: String) -> Date? {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines), mail = DateFormatter()
            (mail.locale, mail.dateFormat) = (Locale(identifier: "en_US_POSIX"), "EEE, d MMM yyyy HH:mm:ss zzz")
            let whole = text.replacing(#/\.\d+/#, with: "")
            return ISO8601DateFormatter().date(from: whole) ?? mail.date(from: text)
        }
        /// Some sites put HTML in a title: its tags go, and its codes are letters.
        private static func plain(_ text: String) -> String {
            let bare = text.replacing(#/<\/?[a-zA-Z][^>]*>/#, with: "")
            let read = CFXMLCreateStringByUnescapingEntities(nil, bare as CFString, nil) as String? ?? bare
            return String(read.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
        }
    }
}

extension URLSession {
    /// Asks a site without the user's cookies, and keeps none of its own.
    static let cookieless: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpCookieAcceptPolicy = .never
        setup.httpShouldSetCookies = false
        return URLSession(configuration: setup)
    }()
}
