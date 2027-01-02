import AppKit
import Core
import DesignKit
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// The message has the address, never the site's title, and the chat reads the page back from what went with it.
@Test func aPageGoesWithTheMessage() {
    let page = PageText(
        title: "Background\ntransfers", note: "The site's words.", text: "Hand long\n````\nuploads over.")
    let address = "https://a.example/docs?x=1"
    let sent = ChatExtra.message(
        "Follow \(address) and #7", [(address, ChatWebPage.block(page)), ("#7", "An issue")])
    let (words, _, extras, _) = PromptBand.split(sent)
    #expect(words == "Follow \(address) and #7" && !words.contains("Background"))
    let pages = ChatWebPage.all(in: extras ?? "")
    #expect(pages.map(\.address) == [address] && pages.map(\.words) == [5])
    #expect(pages.first?.title == "Background transfers")
    #expect(pages.first?.text == "The site's words.\n\nHand long\n````\nuploads over.")
    #expect(ChatExtra.words(in: extras ?? "", but: pages) == "#7")
    // The chat has only the start of a long message: a page cut off there has no line of its own.
    #expect(ChatWebPage.all(in: "\(ChatExtra.heading) \(address)…").isEmpty)
}

@Test func aLongPageIsCut() {
    let page = PageText(title: "", note: "n", text: String(repeating: "ы", count: 40))
    let block = ChatWebPage.block(page, longest: 9)
    #expect(block == " (1 words)\nn\n\nыыыы\n(cut here: the page is longer)")
}

@Test(arguments: [
    ("https://a.example/docs", "a.example/docs"), (" http://localhost:5173/\n", "localhost:5173"),
    ("https://www.a.example", "a.example"), ("see https://a.example", nil), ("https://a.example b", nil),
    ("https://me:pass@a.example/", nil), ("file:///etc/hosts", nil), ("https://", nil)
])
func aPastedLinkIsAPage(pasted: String, word: String?) {
    #expect(ChatWebPage.address(pasted).map(ChatWebPage.short) == word)
}

/// With a browser to read its page, a link that is pasted is a mention of it; without one it is words (`WhatGoesInTests`).
@MainActor @Test func aPastedLinkIsAMentionWithABrowser() throws {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.tested), board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    app.extensions.reload()
    let session = Session(id: "gift", cwd: "/tmp", command: "claude", agent: "claude", status: .idle)
    app.upsert(session)
    let pane = PaneView(session: session, app: app)
    pane.showChat(true)
    board.setString("https://shop.example/cat.jpg", forType: .string)
    #expect(try #require(pane.chat?.model).page(pasted: board)?.word == "@shop.example/cat.jpg")
}

/// The draft keeps which page a word is, for when Kelp starts again.
@MainActor @Test func aDraftKeepsItsPage() {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let extra = ChatExtra(word: "@Transfers", kind: .page, page: "https://a.example")
    ChatDraft(text: "@Transfers", extras: [extra]).keep("s", in: app)
    #expect(ChatDraft.kept("s", in: app).extras == [extra])
}

/// Its title reads on the theme it is shown in, whatever the Mac's own is.
@MainActor @Test(arguments: [true, false]) func aPagesPlateReadsInEitherTheme(dark: Bool) throws {
    let image = ChatPageChip.image("Background transfers", dark: dark)
    let drawn = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    var inks: [CGFloat] = []
    for x in 0..<drawn.pixelsWide {
        for y in 0..<drawn.pixelsHigh {
            guard let color = drawn.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.7 else {
                continue
            }
            inks.append(color.brightnessComponent)
        }
    }
    try #require(!inks.isEmpty)
    #expect(dark ? inks.allSatisfy { $0 > 0.6 } : inks.allSatisfy { $0 < 0.4 })
}
