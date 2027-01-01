import AppKit
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser

// The pages gone to, and how they are kept.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct History {
        /// UserDefaults takes 13 ms to be given a full history, which each page gone to cost the window. Quitting waits.
        @Test func aPageGoneToIsWrittenBehind() throws {
            let kept = BrowserHistory.pages, page = try #require(URL(string: "https://a.example/"))
            defer { BrowserHistory.pages = kept }
            BrowserHistory.clear()
            BrowserHistory.writes.suspend()
            BrowserHistory.pages = full
            BrowserHistory.visited(page, title: "Tides")
            #expect(BrowserHistory.urls.first == page.absoluteString && BrowserHistory.kept().urls.isEmpty)
            let center = NotificationCenter()
            #expect(BrowserHistory.opened(center) == .init())
            BrowserHistory.writes.resume()
            center.post(name: NSApplication.willTerminateNotification, object: nil)
            #expect(BrowserHistory.kept() == BrowserHistory.pages && BrowserHistory.times.count == 1)
        }

        /// A crash right after must not bring back what was taken out, though a full history takes a while to write.
        @Test func aPageTakenOutIsGoneFromTheDisk() {
            let kept = BrowserHistory.pages, urls = full.urls
            defer { BrowserHistory.pages = kept }
            BrowserHistory.pages = full
            BrowserHistory.forget(urls[7])
            #expect(BrowserHistory.kept().urls == urls.filter { $0 != urls[7] })
            BrowserHistory.clear()
            #expect(BrowserHistory.kept() == .init())
        }

        private var full: BrowserHistory.Pages {
            let urls = (0..<BrowserHistory.most).map { "https://site\($0).example/" }
            return .init(urls: urls, titles: Dictionary(uniqueKeysWithValues: zip(urls, urls)))
        }
    }
}
