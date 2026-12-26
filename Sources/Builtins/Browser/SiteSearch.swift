// Searching a site from the one line (⌘T): its name typed, then Tab, then the words. Sites everyone searches are known,
// and any other is once the user searched it.
import Foundation

struct SiteSearch: Hashable {
    let name: String, site: String
    /// The words go at its end.
    let address: String

    static let known = [
        ("YouTube", "youtube.com", "https://www.youtube.com/results?search_query="),
        ("GitHub", "github.com", "https://github.com/search?q="),
        ("Wikipedia", "wikipedia.org", "https://en.wikipedia.org/wiki/Special:Search?search="),
        ("Reddit", "reddit.com", "https://www.reddit.com/search/?q="),
        ("Google", "google.com", "https://www.google.com/search?q="),
        ("Google Maps", "maps.google.com", "https://www.google.com/maps/search/"),
        ("Google Drive", "drive.google.com", "https://drive.google.com/drive/search?q="),
        ("X", "x.com", "https://x.com/search?q="),
        ("Amazon", "amazon.com", "https://www.amazon.com/s?k="),
        ("eBay", "ebay.com", "https://www.ebay.com/sch/i.html?_nkw="),
        ("Claude", "claude.ai", "https://claude.ai/new?q="),
        ("ChatGPT", "chatgpt.com", "https://chatgpt.com/?q="),
        ("Perplexity", "perplexity.ai", "https://www.perplexity.ai/search?q="),
        ("Stack Overflow", "stackoverflow.com", "https://stackoverflow.com/search?q="),
        ("MDN", "developer.mozilla.org", "https://developer.mozilla.org/en-US/search?q="),
        ("Apple Developer", "developer.apple.com", "https://developer.apple.com/search/?q="),
        ("Hacker News", "news.ycombinator.com", "https://hn.algolia.com/?q="),
        ("Hugging Face", "huggingface.co", "https://huggingface.co/models?search="),
        ("npm", "npmjs.com", "https://www.npmjs.com/search?q="),
        ("PyPI", "pypi.org", "https://pypi.org/search/?q="),
        ("crates.io", "crates.io", "https://crates.io/search?q="),
        ("Swift Package Index", "swiftpackageindex.com", "https://swiftpackageindex.com/search?query="),
        ("Docker Hub", "hub.docker.com", "https://hub.docker.com/search?q="),
        ("Twitch", "twitch.tv", "https://www.twitch.tv/search?term="),
        ("IMDb", "imdb.com", "https://www.imdb.com/find/?q="),
        ("Spotify", "open.spotify.com", "https://open.spotify.com/search/")
    ].map { SiteSearch(name: $0, site: $1, address: $2) }

    /// The site the first letters are of: one the user went to before the others. nil for a letter alone, which says
    /// too little.
    static func find(_ typed: String, in visited: [String]) -> SiteSearch? {
        let typed = BrowserHistory.bare(typed.lowercased())
        guard typed.count >= 2 || typed == "x" else { return nil }
        func fits(_ search: SiteSearch) -> Bool {
            search.name.lowercased().hasPrefix(typed) || search.site.hasPrefix(typed)
        }
        let known = known.filter(fits)
        for url in visited {
            // Of two on one site, the nearer: drive.google.com is Google's too.
            let there = known.filter { $0.isOn(url) }.max { $0.site.count < $1.site.count }
            if let there { return there.inLanguage(of: url) }
            if let own = learned(from: url), fits(own) { return own }
        }
        return known.first
    }

    /// Whether a page is on the site, or on a part of it with a name of its own.
    func isOn(_ url: String) -> Bool {
        guard let parts = URLComponents(string: url), let host = parts.host?.lowercased() else { return false }
        let name = BrowserHistory.bare(host) + (parts.port.map { ":\($0)" } ?? "")
        return name == site || name.hasSuffix("." + site)
    }

    /// A site's own search, from the address of one the user made there.
    static func learned(from url: String) -> SiteSearch? {
        guard url.contains("?"), var parts = URLComponents(string: url), let site = SiteIcons.site(url),
            parts.user == nil,
            let asked = parts.queryItems?.first(where: { item in
                item.value?.isEmpty == false
                    && (names.contains(item.name.lowercased()) || item.name == "s" && ["", "/"].contains(parts.path))
            })
        else { return nil }
        (parts.queryItems, parts.fragment) = ([URLQueryItem(name: asked.name, value: "")], nil)
        return parts.string.map {
            SiteSearch(name: BrowserHistory.bare(site), site: BrowserHistory.bare(site), address: $0)
        }
    }
    private static let names: Set = ["q", "query", "search", "search_query", "keyword", "keywords", "searchterm"]

    /// Wikipedia in the language the user reads it in.
    private func inLanguage(of url: String) -> SiteSearch {
        guard site == "wikipedia.org", let host = URL(string: url)?.host?.lowercased(),
            let language = host.split(separator: ".").first, language != "www", language != "wikipedia"
        else { return self }
        return SiteSearch(name: name, site: site, address: address.replacing("//en.", with: "//\(language)."))
    }
}

extension BrowserPlace {
    /// What the bar offers while a site is searched: its search, then its pages the user went to.
    func siteRows(_ typed: String, on search: SiteSearch) -> [AddressSuggestions.Row] {
        let titles = BrowserHistory.titles
        let theirs = BrowserHistory.urls.filter(search.isOn)
        let found =
            typed.isEmpty
            ? Array(BrowserHistory.distinct(theirs, titles: titles).prefix(6))
            : BrowserHistory.matches(typed, in: theirs, titles: titles, most: 6)
        return (typed.isEmpty ? [] : [.site(search, typed)]) + found.map { .visited($0, title: titles[$0] ?? "") }
    }
}
