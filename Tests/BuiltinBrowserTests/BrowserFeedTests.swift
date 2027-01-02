import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// Folders of a site's news: reading its feed, and a tab for each new article until the user closes it.

private func at(_ address: String) -> URL { URL(string: address) ?? URL(fileURLWithPath: "/") }

private let rss = """
    <?xml version="1.0" encoding="UTF-8"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel>
    <title>The  Paper</title><link>https://a.example/</link>
    <image><title>Logo</title><link>https://a.example/logo</link></image>
    <item><title><![CDATA[<b>One</b> &amp; only]]></title><link> https://a.example/1 </link>
    <media:title>No</media:title></item>
    <item><title>Two&amp;#8217;s</title><link>/2</link></item>
    <item><title>Again</title><link>https://a.example/1</link></item>
    <item><title>Bad</title><link>javascript:alert(1)</link></item><item><title>Nowhere</title></item>
    </channel></rss>
    """
private let atom = """
    <feed xmlns="http://www.w3.org/2005/Atom"><title>Notes</title><link href="https://b.example/"/>
    <entry><title type="xhtml"><div>First <i>note</i></div></title><link rel="self" href="https://b.example/feed/1"/>
    <link rel="alternate" href="https://b.example/1"/><link href="https://b.example/1/comments"/></entry></feed>
    """

@Test func aFeedIsReadWhateverItsKind() {
    #expect(
        Feed.read(Data(rss.utf8), at: at("https://a.example/feed.xml"))
            == Feed(
                title: "The Paper",
                items: [
                    .init(address: "https://a.example/1", title: "One & only"),
                    .init(address: "https://a.example/2", title: "Two’s")
                ]))
    #expect(
        Feed.read(Data(atom.utf8), at: at("https://b.example/feed"))
            == Feed(title: "Notes", items: [.init(address: "https://b.example/1", title: "First note")]))
    for other in ["", "<html><head><title>404</title></head></html>", "{}", "<!doctype html><p>Not here"] {
        #expect(Feed.read(Data(other.utf8), at: at("https://a.example")) == nil)
    }
}

@Test(arguments: [
    (#"<link rel="alternate" type="application/rss+xml" title="x" href="/feed?a=1&amp;b=2">"#, "/feed?a=1&b=2"),
    (#"<LINK href='atom.xml' type='application/atom+xml' rel=alternate />"#, "/news/atom.xml"),
    (#"<link type=application/rss+xml href=https://a.example/rss>"#, "/rss"),
    (#"<link rel="stylesheet" href="/x.css"><a href="/feed">application/rss+xml</a>"#, nil),
    (#"<link type="application/rss+xml" href="file:///etc/passwd">"#, nil)
])
func aPageNamesItsFeed(page: String, to: String?) {
    #expect(
        Feed.link(in: "<head>\(page)</head>", at: at("https://a.example/news/"))?.absoluteString
            == to.map { "https://a.example" + $0 })
}

/// The newest come first, whatever the feed's own order, and stay as they are when one doesn't say when it came out.
@Test func articlesComeByTheirDates() throws {
    func read(_ dates: String...) -> [String]? {
        let items = dates.enumerated().map { "<item><link>/\($0)</link>\($1)</item>" }
        let feed = Feed.read(Data("<rss><channel>\(items.joined())</channel></rss>".utf8), at: at("https://a.example"))
        return feed?.items.map { String($0.address.suffix(1)) }
    }
    let old = "<pubDate>Tue, 1 Dec 2026 08:00:00 GMT</pubDate>",
        new = "<pubDate>Wed, 23 Dec 2026 08:00:00 +0100</pubDate>"
    let last = "<dc:date>2026-12-24T09:00:00.120Z</dc:date>"
    #expect(read(old, new, last) == ["2", "1", "0"])
    #expect(read(old, "", new) == ["0", "1", "2"])
}

private func feed(_ numbers: Int...) -> Feed {
    Feed(title: "A", items: numbers.map { .init(address: "https://a.example/\($0)", title: "Article \($0)") })
}

@Test func aFoldersArticlesAreTheNewestTheUserHasntClosed() throws {
    var tabs = PlaceTabs()
    let mine = tabs.open("https://b.example")
    let folder = tabs.makeLive("A", from: .init(feed: .init(url: "https://a.example/feed", most: 3)))
    func titles() -> [String] { tabs.pages.filter { $0.group == folder }.map(\.title) }
    func id(_ number: Int) throws -> String { try #require(tabs.pages.first { $0.title == "Article \(number)" }?.id) }

    tabs.fill(folder, with: feed(4, 3, 2, 1), open: [])
    #expect(titles() == ["Article 4", "Article 3", "Article 2"] && tabs.front == mine)
    tabs.close(try id(3))
    tabs.fill(folder, with: feed(4, 3, 2, 1), open: [])
    #expect(titles() == ["Article 4", "Article 2", "Article 1"])   // the next one takes its place
    tabs.reopen()
    tabs.front = mine
    tabs.fill(folder, with: feed(4, 3, 2, 1), open: [])
    #expect(titles().contains("Article 3") && tabs.group(folder)?.live?.feed?.gone == [])

    tabs.close(try id(4))
    tabs.fill(folder, with: feed(4, 3, 2, 1), open: [])
    let open = try id(2), named = try id(1)
    tabs.name(named, "Mine")
    tabs.fill(folder, with: feed(7, 6, 5, 4), open: [open])   // one is open, one was looked at, one has a name
    #expect(Set(titles()) == Set([7, 6, 5, 3, 2, 1].map { "Article \($0)" }))
    let read = try id(3)
    tabs.pages[tabs.index(read) ?? 0].goHome()
    tabs.name(named, "")
    tabs.fill(folder, with: feed(9, 8, 7), open: [])
    #expect(titles() == ["Article 9", "Article 8", "Article 7"])
    tabs.fill(folder, with: feed(), open: [])   // the site had a bad moment
    tabs.fill(folder, with: feed(9, 4, 3), open: [])
    #expect(titles() == ["Article 9", "Article 3"] && tabs.group(folder)?.live?.feed?.gone?.count == 1)
    let kept = try JSONDecoder().decode(PlaceTabs.self, from: JSONEncoder().encode(tabs))
    #expect(kept == tabs)
}

@MainActor private func browser(_ answers: @escaping @MainActor (URL) throws -> (Data, URL)) throws -> (
    MainWindowController, BrowserPlace
) {
    _ = testHome
    Feed.fetch = answers
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    let place = try app.workbench.openBrowser()
    place.restore()
    return (main, place)
}

@Suite(.serialized) @MainActor struct FeedFolderTests {
    @Test func aSitesNewsComesInAFolder() async throws {
        let kept = Feed.fetch
        defer { Feed.fetch = kept }
        var asked: [String] = [], news = rss, fails = false
        let (main, place) = try browser { url in
            asked.append(url.absoluteString)
            if fails { throw Feed.Problem(errorDescription: "It’s down") }
            switch url.path {
            case "/feed": return (Data(news.utf8), url)
            case "/": return (Data(#"<link type="application/rss+xml" href="/feed">"#.utf8), url)
            default: return (Data("<p>An article".utf8), url)
            }
        }
        defer { main.window?.orderOut(nil) }
        await place.feeds.add("a.example/some/article")   // which doesn't name it, but the site's first page does
        #expect(
            asked.prefix(3)
                == ["https://a.example/some/article", "https://a.example/", "https://a.example/feed"])
        let folder = try #require(place.tabs.groups.first)
        #expect(folder.name == "The Paper" && folder.live?.feed?.url == "https://a.example/feed")
        func titles() -> [String] { place.tabs.pages.filter { $0.group == folder.id }.map(\.title) }
        #expect(try await waitFor { titles() == ["One & only", "Two’s"] })
        #expect(place.live.count == 1)   // nothing loads by itself
        await place.feeds.add("https://a.example")
        #expect(place.tabs.groups.count == 1)

        let first = try #require(place.tabs.pages.first { $0.title == "Two’s" }?.id)
        #expect(place.ending(first) == .close && place.side.menu(for: first)?.item(withTitle: "Close Tab") != nil)
        place.finish(first)
        #expect(try await waitFor { titles() == ["One & only"] })

        news = rss.replacingOccurrences(
            of: "<item><title><!", with: "<item><title>New</title><link>/3</link></item><item><title><!")
        let count = asked.count
        place.feeds.readDue()
        #expect(asked.count == count)   // it was read just now
        place.feeds.readDue(now: .now.addingTimeInterval(FeedFolders.every + 1))
        #expect(try await waitFor { titles() == ["New", "One & only"] })

        fails = true
        await place.feeds.read("https://a.example/feed")
        #expect(titles() == ["New", "One & only"])
        #expect(place.folders.note(folder, count: 2) == .init(words: "Can’t read", why: "It’s down"))
        let menu = try #require(place.side.menu(of: folder.id))
        #expect(menu.items.contains { $0.title.hasPrefix("Updated at") } && menu.item(withTitle: "Update Now") != nil)
        menu.item(withTitle: "Show")?.submenu?.performActionForItem(at: 0)
        #expect(place.tabs.groups.first?.live?.feed?.most == 5)
    }

    @Test func aSiteWithoutNewsMakesNoFolder() async throws {
        let kept = Feed.fetch
        defer { Feed.fetch = kept }
        let (main, place) = try browser { (Data("<p>Hello".utf8), $0) }
        defer { main.window?.orderOut(nil) }
        for address in ["a.example", "https://a.example/x", "not an address", ""] { await place.feeds.add(address) }
        #expect(place.tabs.groups.isEmpty)
    }
}
