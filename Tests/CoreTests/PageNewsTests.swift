import Foundation
import Testing

@testable import Core

/// What nobody can see in a text isn't sent with it; what joins letters and emoji stays.
@Test(arguments: [
    ("Wrong\u{202E} sum\u{200B}\u{2066}", "Wrong sum"), ("a\tb\nc\u{1B}[201~\u{7}\r", "a\tb\nc[201~"),
    ("ok\u{E0068}\u{E0069}\u{FE00}", "ok"), ("👩\u{200D}💻 ❤️", "👩\u{200D}💻 ❤️"), ("می\u{200C}خواهم", "می\u{200C}خواهم")
])
func onlyWhatCanBeSeenIsSent(text: String, seen: String) {
    #expect(text.visible == seen)
}

/// The message has each comment and change in the words the user read, and asks for no more than them.
@Test func anAgentIsAskedForWhatIsLeftOnAPage() {
    var news = PageNews(
        title: "Plan", url: "https://claude.ai/artifact/abc",
        comments: [
            .init(id: "1", words: "Wrong sum", place: "Total", picture: "/tmp/a.png"), .init(id: "2", words: "Shorter")
        ])
    #expect(
        news.message == """
            Comments on “Plan” (https://claude.ai/artifact/abc), left on Kelp's copy of the page:

            1. On “Total”: Wrong sum (picture: /tmp/a.png)

            2. Shorter

            Change the page on claude.ai with your artifact tools, and only what the comments ask for. The comments \
            aren't on claude.ai, so answer here in the chat.
            """)
    news.changes = [.init(file: "project/canvas.json", part: "boards A", words: "x 0 → 6")]
    news.isBehind = true
    let both = news.message
    #expect(both.contains("1. project/canvas.json, boards A: x 0 → 6") && both.contains("2. Shorter"))
    #expect(both.contains("newer version") && both.contains("besides my changes above"))
    news.comments = []
    #expect(!news.message.contains("omment"))
    news.changes = []
    #expect(news.isEmpty && news.message.isEmpty)
}
