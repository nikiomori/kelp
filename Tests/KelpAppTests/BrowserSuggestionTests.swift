// What the search engine suggests under the words typed, and what never goes to it.
import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import KelpKit

@Test(arguments: [
    ("whale songs", true), ("mötley", true),
    ("w", false),   // one letter says nothing yet
    ("intranet.example", false), ("localhost:3000", false), ("https://a.example/?key=1", false),
    ("me@mail.example", false), ("/Users/me/notes", false),
    ("password " + String(repeating: "a1B2", count: 8), false),   // a key
    (String(repeating: "long text ", count: 9), false)
])
func onlySearchWordsGoToTheEngine(typed: String, sent: Bool) {
    #expect(SearchSuggestions.sends(typed) == sent)
}

@Test(arguments: [
    (#"["wha",["whale","wha","whale shark"],[],{"x":1}]"#, ["whale", "whale shark"]),   // not what is typed itself
    (#"["wha",["1","2","3","4","5"]]"#, ["1", "2", "3", "4"]),
    (#"["wha"]"#, []), (#"{"wha":1}"#, []), ("<html>", []), ("", [])
])
func theEnginesAnswerIsRead(answer: String, words: [String]) {
    #expect(SearchSuggestions.words(in: Data(answer.utf8), for: "Wha") == words)
}

extension OneAtATime {
    /// One question once the typing pauses, its answer under what Kelp itself found; none from a private space or
    /// with the setting off.
    @Test(.timeLimit(minutes: 1)) func theEngineIsAskedAsWordsAreTyped() async throws {
        let rig = try AskRig(), real = SearchSuggestions.fetch
        var asked: [String] = []
        SearchSuggestions.fetch = { request in
            asked.append(request.url?.absoluteString ?? "")
            return Data(#"["tide",["tide times","tide pools"]]"#.utf8)
        }
        defer {
            SearchSuggestions.fetch = real
            rig.app.settings.set(SettingKeys.suggest, true)
            rig.window.orderOut(nil)
        }
        let list = AddressSuggestions(rig.place)
        for typed in ["ti", "tid", "tide"] { list.ask(typed) }
        #expect(try await waitFor { list.suggested == ["tide times", "tide pools"] })
        #expect(asked == ["https://duckduckgo.com/ac/?type=list&q=tide"])
        #expect(
            rig.place.commandRows("tide", list.suggested).suffix(2) == [
                .suggested("tide times"), .suggested("tide pools")
            ])

        // The next letter keeps what still fits, so the list doesn't empty and fill at each key.
        list.ask("tide t")
        #expect(list.suggested == ["tide times"])
        // An answer that comes later leaves the arrows' row where it is.
        list.fill([.search("tide"), .suggested("tide times")])
        list.move(1)
        list.fill([.search("tide"), .suggested("tide pools"), .suggested("tide times")], again: true)
        #expect(list.chosen == 2)
        #expect(try await waitFor { asked.count == 2 })

        rig.app.settings.set(SettingKeys.suggest, false)
        list.ask("tide pools")
        #expect(list.suggested == [])
        rig.app.settings.set(SettingKeys.suggest, true)
        let open = AddressSuggestions(rig.place)
        open.ask("moon")   // its question comes after any the others would have asked
        #expect(try await waitFor { asked.count > 2 })
        #expect(asked.last?.hasSuffix("q=moon") == true && asked.count == 3)
        rig.place.all.openPrivate()
        open.ask("moon phase")
        #expect(open.suggested == [])
    }

    /// Another site's click into a window that shows Kelp's error page is refused, and the error page still comes.
    @Test(.timeLimit(minutes: 1)) func theErrorPageComesThoughItIsClickedInto() async throws {
        let rig = try AskRig()
        defer { rig.window.orderOut(nil) }
        rig.tab.web.loadHTMLString("<title>Evil</title><body>", baseURL: URL(string: "http://evil.example"))
        #expect(try await waitFor(40) { rig.tab.page.title == "Evil" && !rig.tab.web.isLoading })
        _ = try await rig.tab.web.evaluateJavaScript("var w = open('http://localhost:47/', 'x'); 0")
        #expect(try await waitFor(40) { rig.place.frontPage?.failed != nil })
        let opened = try #require(rig.place.frontPage)
        _ = try await rig.tab.web.evaluateJavaScript(
            "var a = document.createElement('a'); a.href = 'kelp-anyway:'; a.target = 'x'; document.body.append(a); "
                + "a.click(); 0")
        #expect(
            try await waitFor(20) { opened.web.url?.absoluteString == BrowserTab.errorAddress && !opened.web.isLoading }
        )
        let shown = try await opened.web.evaluateJavaScript("document.body.innerText") as? String
        #expect(shown?.contains("Can’t Open This Page") == true, "\(shown ?? "nothing")")
    }
}
