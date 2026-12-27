import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// "@" in a chat: the web page the user was on stands first, and the agent gets its address and its text.

private func row(_ title: String, _ note: String, _ section: ChatPick.Section) -> ChatPick.Row {
    .init(title: title, note: note, insert: title + " ", section: section)
}

/// It stands first, and leaves when what is typed looks for something else, so ↩ takes the file.
@Test(arguments: [
    ("", ["Six ways to draw a tide", "f0", "f1", "f2", "f3", "f4"]),
    ("ti", ["Six ways to draw a tide", "f0", "f1", "f2", "f3", "f4"]),
    ("charts", ["Six ways to draw a tide", "f0", "f1", "f2", "f3", "f4"]),
    ("way.t", (0..<7).map { "f\($0)" }), ("aw", (0..<7).map { "f\($0)" })
])
func thePageStandsFirst(query: String, shown: [String]) {
    let rows = ChatPick.mentions(
        page: row("Six ways to draw a tide", "charts.example", .page),
        files: (0..<7).map { row("f\($0)", "", .files) }, chats: [], project: [], query)
    #expect(rows.map(\.title) == shown)
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct ThePageAfterAt {
        private func load(_ page: BrowserTab, _ title: String, at address: String) async throws {
            page.wakeForAgent()
            page.web.loadHTMLString(
                "<title>\(title)</title><p>High water comes twice a day.</p>", baseURL: URL(string: address))
            #expect(try await waitFor(20) { page.page.url?.absoluteString == address && page.page.title == title })
        }

        /// Its word goes in the sentence, and what the agent gets has its address, its text as it is now, and that the
        /// words are the site's. Once the tab shows another page, the address alone is left.
        @Test(.timeLimit(minutes: 1)) func theAgentGetsItsAddressAndText() async throws {
            let chats = try ChatPagesRig()
            defer { chats.end() }
            let page = try #require(chats.place.frontPage), model = ChatModel(id: "s1", app: chats.halves.app)
            #expect(model.pageToMention() == nil)   // a new tab
            try await load(page, "Six ways to draw a tide", at: "https://charts.example/six-ways")

            let picker = ChatPicker(model: model)
            picker.typed("Draw it like @", caret: 14)
            #expect(try await waitFor { picker.isOpen })
            let row = try #require(picker.rows.first)
            #expect(row.title == "Six ways to draw a tide" && row.note == "charts.example" && row.section == .page)
            picker.took(row)
            model.draft.text = "Draw it like " + row.insert
            model.keepDraft()
            #expect(ChatDraft.kept("s1", in: chats.halves.app) == model.draft && model.draft.extras.count == 1)

            _ = try await page.web.evaluateJavaScript("document.querySelector('p').textContent += ' Or once.'")
            let sent = try #require(await model.written(model.draft))
            #expect(sent.hasPrefix("Draw it like @Six ways to draw a tide\n\n"))
            #expect(sent.contains("https://charts.example/six-ways"))
            #expect(sent.contains("High water comes twice a day. Or once.") && sent.contains(BrowserTab.sitesWords))

            try await load(page, "Harbour cam", at: "https://harbour.example/")
            let later = try #require(await model.written(model.draft))
            #expect(later.contains("https://charts.example/six-ways") && !later.contains("High water"))
        }

        /// A site chooses its title. As a word after "@" it must not name a file, which the agent would open.
        @Test(
            .timeLimit(minutes: 1),
            arguments: [
                ("/etc/hosts", "@etc hosts"), ("@~/.ssh/id_rsa", "@.ssh id_rsa"), ("//", "@charts.example"),
                ("A very long title that would fill the whole field", "@A very long title that would fill the w…")
            ])
        func aTitleIsNoPath(title: String, word: String) async throws {
            let chats = try ChatPagesRig()
            defer { chats.end() }
            let page = try #require(chats.place.frontPage), model = ChatModel(id: "s1", app: chats.halves.app)
            try await load(page, title, at: "https://charts.example/")
            #expect(model.pageToMention()?.extra?.word == word)
            let at = try #require(chats.place.tabs.index(chats.place.tabs.front))
            chats.place.tabs.pages[at].title = "The page before"   // the list hears of a new title a moment later
            #expect(model.pageToMention()?.extra?.word == word)
        }
    }
}
