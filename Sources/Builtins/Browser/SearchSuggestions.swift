// What the search engine suggests for the words being typed. They go to it as they are typed, so never from a private
// tab, and never what looks like an address, a password or a key. Settings › Browser turns it off.
import AppKit
import Core
import KelpKit
import os

extension SettingKeys {
    static let suggest = Setting("browser.searchSuggestions", true)
}

extension SearchEngine {
    /// Where it suggests searches: the words go at the end, and the answer is `["words", ["suggestion", …]]`.
    var suggests: String {
        switch self {
        case .duckduckgo: "https://duckduckgo.com/ac/?type=list&q="
        case .google: "https://suggestqueries.google.com/complete/search?client=firefox&oe=utf-8&q="
        case .bing: "https://www.bing.com/osjson.aspx?query="
        case .yandex: "https://suggest.yandex.com/suggest-ff.cgi?part="
        case .brave: "https://search.brave.com/api/suggest?q="
        case .ecosia: "https://ac.ecosia.org/autocomplete?type=list&q="
        }
    }
}

@MainActor
enum SearchSuggestions {
    /// Asks the engine, without the user's cookies. Tests have one of their own; without it a test asks nobody, as
    /// Kelp isn't the app in front there.
    static var fetch: @MainActor (URLRequest) async throws -> Data = { request in
        guard NSApp?.isActive == true else { return Data() }
        return try await session.data(for: request).0
    }
    private static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpCookieAcceptPolicy = .never
        setup.httpShouldSetCookies = false
        setup.timeoutIntervalForRequest = 3
        return URLSession(configuration: setup)
    }()

    /// Whether the words may go out while they are typed.
    nonisolated static func sends(_ typed: String) -> Bool {
        (2...80).contains(typed.count) && !BrowserHistory.isAddress(typed) && !typed.contains(where: "@/\\:".contains)
            && !typed.split(separator: " ").contains(where: looksSecret)
    }
    /// A key, or a password someone pasted: long, or of 8 letters and more, small and capital with digits among them.
    nonisolated private static func looksSecret(_ word: some StringProtocol) -> Bool {
        word.count > 25
            || word.count >= 8 && word.contains(where: \.isNumber) && word.contains(where: \.isUppercase)
                && word.contains(where: \.isLowercase)
    }

    nonisolated static func words(in answer: Data, for typed: String, most: Int = 4) -> [String] {
        guard !answer.isEmpty,
            let read = Logger.kelp("browser").attempt(
                "reading search suggestions", { try JSONSerialization.jsonObject(with: answer) }),
            let list = read as? [Any], list.count > 1, let words = list[1] as? [String]
        else { return [] }
        return Array(words.filter { $0.lowercased() != typed.lowercased() }.prefix(most))
    }

    /// Asks as the browser does: Bing, and some sites with a feed, answer no one else.
    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + BrowserTab.safariName, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The engine's words for these, or none: a list without them says nothing about it.
    static func ask(_ typed: String, _ engine: SearchEngine) async -> [String] {
        guard let url = URL(string: BrowserTab.query(typed, at: engine.suggests)) else { return [] }
        do {
            return words(in: try await fetch(request(url)), for: typed)
        } catch {
            Logger.kelp("browser").debug("no search suggestions: \(error)")
            return []
        }
    }
}
