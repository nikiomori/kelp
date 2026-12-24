import AppKit
import Core
import SwiftUI
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// Searching a site from the command bar: which site the letters are of, where its search is, and Tab in the bar.

@Test(
    arguments: [
        ("you", [], "https://www.youtube.com/results?search_query="),
        ("x", [], "https://x.com/search?q="),
        ("y", [], nil), ("", [], nil), ("nothing like it", [], nil),
        ("stack o", [], "https://stackoverflow.com/search?q="),
        ("www.git", [], "https://github.com/search?q="),
        ("wiki", ["https://ru.wikipedia.org/wiki/Kelp"], "https://ru.wikipedia.org/wiki/Special:Search?search="),
        ("google", ["https://drive.google.com/drive/home"], "https://drive.google.com/drive/search?q="),   // seen last
        // Any other site, once it was searched. What else its address had doesn't come along.
        ("shop", ["https://shop.example/find?page=2&q=old+shoes&token=1#top"], "https://shop.example/find?q="),
        ("blog", ["https://blog.example/?s=tides"], "https://blog.example/?s="),
        ("blog", ["https://blog.example/post?s=1", "https://blog.example/?q=", "https://me:pw@blog.example/?q=a"], nil)
    ] as [(String, [String], String?)])
func aSiteIsSearchedFromItsFirstLetters(typed: String, visited: [String], address: String?) {
    #expect(SiteSearch.find(typed, in: visited)?.address == address)
}

@Test func everyKnownSearchIsAWholeAddress() {
    for search in SiteSearch.known {
        let url = URL(string: BrowserTab.query("a b&c/d?", at: search.address))
        #expect(url?.scheme == "https" && url?.absoluteString.hasSuffix("a%20b%26c%2Fd%3F") == true, "\(search.name)")
    }
    #expect(Set(SiteSearch.known.map(\.name)).count == SiteSearch.known.count)
}

@Test(arguments: [
    ("https://en.wikipedia.org/wiki/Tide", "wikipedia.org", true), ("https://x.com/kelp", "x.com", true),
    ("https://x.company.com/", "x.com", false), ("https://netflix.com/", "x.com", false),
    ("http://localhost:3000/a", "localhost:3000", true), ("http://localhost:4000/a", "localhost:3000", false)
])
func aPageIsOnItsSite(url: String, site: String, want: Bool) {
    #expect(SiteSearch(name: site, site: site, address: "").isOn(url) == want)
}

extension OneAtATime {
    /// Tab makes the bar the site's, Delete in the empty field makes it everyone's again. The words go to the site and
    /// not to the search engine.
    @Test(.timeLimit(minutes: 2)) func tabSearchesASite() async throws {
        _ = testHome
        let real = SearchSuggestions.fetch,
            kept = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var asked: [String] = []
        SearchSuggestions.fetch = { request in
            asked.append(request.url?.absoluteString ?? "")
            return Data("[]".utf8)
        }
        UserDefaults.standard.setVolatileDomain(
            [
                BrowserHistory.key: [
                    "https://shop.example/find?q=shoes", "https://shop.example/boots", "https://b.example/"
                ],
                BrowserHistory.titlesKey: ["https://shop.example/boots": "Rain boots"]
            ], forName: UserDefaults.argumentDomain)
        defer {
            SearchSuggestions.fetch = real
            UserDefaults.standard.setVolatileDomain(kept, forName: UserDefaults.argumentDomain)
        }
        let app = AppModel(builtins: Builtins.all)
        app.extensions.reload()
        let main = MainWindowController(app: app), window = try #require(main.window)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 1100, height: 800))
        app.workbench.switchPlace()
        let place = try #require(app.workbench.place as? BrowserPlace)
        place.restore()
        place.showCommand()
        func field() -> NSTextView? {
            (window.firstResponder as? NSTextView).flatMap {
                $0.isDescendant(of: place.command ?? NSView()) ? $0 : nil
            }
        }
        func type(_ text: String) {
            field()?.string = text
            field()?.didChangeText()
        }
        func press(_ code: UInt16, _ text: String) throws {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil,
                        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
        }
        let list = try #require(place.command?.list)
        #expect(try await waitFor(20) { field() != nil })
        type("shop")
        #expect(try await waitFor { list.rows.contains(.search("shop")) })
        try press(48, "\t")
        #expect(
            try await waitFor {
                field()?.string == "" && !list.rows.contains { if case .tab = $0 { true } else { false } }
            })
        #expect(
            list.rows == [
                .visited("https://shop.example/find?q=shoes", title: ""),
                .visited("https://shop.example/boots", title: "Rain boots")
            ])
        asked = []
        type("red hats")
        let search = try #require(SiteSearch.find("shop", in: BrowserHistory.urls))
        #expect(try await waitFor { list.rows == [.site(search, "red hats")] })

        type("")
        #expect(try await waitFor { list.rows.count == 2 })
        try press(51, "\u{7F}")
        #expect(try await waitFor { list.rows.contains(.visited("https://b.example/", title: "")) })
        type("shop")
        #expect(try await waitFor { list.rows.contains(.search("shop")) })
        try press(48, "\t")
        #expect(try await waitFor { field()?.string == "" })
        type("red hats")
        #expect(try await waitFor { list.rows.first == .site(search, "red hats") })
        try press(36, "\r")
        #expect(try await waitFor { place.tabs[place.tabs.front]?.address == "https://shop.example/find?q=red%20hats" })
        #expect(place.command == nil && !asked.contains { $0.contains("hats") })
    }
}
