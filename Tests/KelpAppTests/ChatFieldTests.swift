import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

// What the chat view's message field takes: commands and files from its lists, tiles, the last message again, and the
// words left in it.

@Test(
    arguments: [
        ("/", 1, ChatPick.Kind.command, "", 0), ("/comp", 5, .command, "comp", 0), ("/comp", 3, .command, "co", 0),
        ("see @Sou", 8, .file, "Sou", 4), ("a\n@b/c", 6, .file, "b/c", 2), ("@", 1, .file, "", 0)
    ] as [(String, Int, ChatPick.Kind, String, Int)])
func theWordAtTheCaretOpensAList(text: String, caret: Int, kind: ChatPick.Kind, query: String, start: Int) {
    let range = NSRange(location: start, length: caret - start)
    #expect(ChatPick.at(caret, in: text) == ChatPick(kind: kind, query: query, range: range))
}

@Test(arguments: [("", 0), ("a /comp", 7), ("/Users/me", 9), ("me@home", 7), ("/comp now", 9), ("@a ", 3), ("@a", 9)])
func otherWordsOpenNone(text: String, caret: Int) { #expect(ChatPick.at(caret, in: text) == nil) }

@Test(arguments: [
    ("co", ["/compact", "/context", "/ponytail:compare"]), ("com", ["/compact", "/ponytail:compare"]),
    ("TEXT", ["/context"]), ("zz", []), ("", ["/ponytail:compare", "/compact", "/context"])
])
func commandsThatStartWithTheWordComeFirst(query: String, found: [String]) {
    let all = ["ponytail:compare", "compact", "context"].map {
        ChatPick.Row(title: "/" + $0, note: "", insert: "/\($0) ")
    }
    #expect(ChatPick.commands(all, query).map(\.title) == found)
}

@Test func theBestFileComesFirst() {
    let paths = ["docs/changes.md", "Sources/Chat/ChatFoot.swift", "Sources/My Files/chat.txt"]
    let rows = ChatPick.files(paths, paths.map(ProjectFiles.FuzzyPath.init), "chat.txt", to: "claude")
    #expect(rows.first == .init(title: "chat.txt", note: "Sources/My Files", insert: "@\"Sources/My Files/chat.txt\" "))
    let plain = ChatPick.files(paths, paths.map(ProjectFiles.FuzzyPath.init), "chatfoot", to: "codex")
    #expect(plain.map(\.insert) == ["Sources/Chat/ChatFoot.swift "])
}

@Test(arguments: [
    (" Look ", ["/a/b.png"], "claude", "@/a/b.png Look"), ("Look", ["/a/my b.png"], "claude", "@\"/a/my b.png\" Look"),
    ("Look", ["/a/b.png", "/c.txt"], "codex", "/a/b.png /c.txt Look"), ("", ["/a/b.png"], "claude", "@/a/b.png"),
    ("/review", ["/c.txt"], "claude", "/review @/c.txt"), ("Hi", [], "claude", "Hi")
])
func filesGoWithTheWords(text: String, files: [String], agent: String, message: String) {
    #expect(ChatDraft(text: text, files: files).message(to: agent) == message)
}

@Test func upBringsBackWhatWasSent() {
    var history = ChatHistory()
    let sent = ["one", "two"]
    #expect(history.step(1, field: "", sent: sent) == "two")
    #expect(history.step(1, field: "two", sent: sent) == "one")
    #expect(history.step(1, field: "one", sent: sent) == nil)   // the first one
    #expect(history.step(-1, field: "one", sent: sent) == "two")
    #expect(history.step(1, field: "two!", sent: sent) == nil)   // changed: the arrows are the field's
    #expect(history.step(-1, field: "two", sent: sent) == "")
    #expect(history.step(-1, field: "", sent: sent) == nil)
    #expect(history.step(1, field: "", sent: sent) == "two")   // from the last one again
    #expect(history.step(1, field: "", sent: []) == nil)
}

@MainActor private func session(_ id: String, _ agent: String = "claude", cwd: String = "/p") -> Session {
    Session(id: id, worktreeId: "w", cwd: cwd, command: agent, agent: agent, status: .idle)
}

extension OneAtATime {
    /// The commands one chat was told are there at once for the next one in its folder, not for one elsewhere.
    @Test func commandsKnownInAFolderAreThereAtOnce() async {
        let app = BareApp().app
        app.sessions = [session("a"), session("b", cwd: "/q")]
        let known = SessionOffers.Offers(commands: [.init(name: "compact", about: "", skill: false)])
        app.part { ChatOffers() }.byPlace[["/p", ""]] = known
        #expect(await ChatModel(id: "a", app: app).offers() == known)
        #expect(await ChatModel(id: "b", app: app).offers() == .init())
    }

    /// What isn't sent stays with its chat, and goes with it.
    @Test func unsentWordsStayWithTheirChat() {
        let app = BareApp().app
        app.sessions = [session("a"), session("b")]
        let model = ChatModel(id: "a", app: app)
        model.draft = ChatDraft(text: "Half a", files: ["/on/the/host.png"])
        model.keepDraft()
        #expect(ChatModel(id: "a", app: app).draft == model.draft && ChatModel(id: "b", app: app).draft.isEmpty)
        app.sessions.removeFirst()
        ChatDraft(text: "b").keep("b", in: app)
        #expect(app.uiState[ChatDraft.key]?["a"] == nil)
        ChatDraft().keep("b", in: app)
        #expect(app.uiState[ChatDraft.key] == nil)
    }

    /// Each menu marks what the chat runs with, and the efforts are its own model's.
    @Test func theMenusMarkWhatTheChatRunsWith() {
        let model = ChatModel(id: "a", app: BareApp().app)
        let offers = SessionOffers.Offers(
            models: [
                .init(id: "opus", name: "Opus 5.6", efforts: ["low", "xhigh"]),
                .init(id: "haiku", name: "Haiku 5.5", efforts: ["low", "high"])
            ], modes: [.manual, .plan])
        let line = ChatSetupLine(
            model: model, setup: ChatSetup(model: "claude-haiku-5-5", effort: "high", mode: .plan))
        func said(_ rows: [ChoiceMenu.Row]) -> [String] { rows.map { $0.title + ($0.now ? " Now" : "") } }
        #expect(said(line.models(offers)) == ["Opus 5.6", "Haiku 5.5 Now"])
        #expect(said(line.efforts(offers)) == ["Low", "High Now"])
        #expect(said(line.modes(offers)) == ["Manual mode", "Plan mode Now"])
        #expect(line.models(.init()).isEmpty && line.efforts(.init()).isEmpty)
    }

    /// Only a Claude Code on this Mac has its model, effort and mode changed from the chat.
    @Test func onlyAClaudeHereCanBeChanged() {
        let app = BareApp().app
        app.sessions = [session("a"), session("b", "codex"), session("c")]
        app.sessions[2].tmux = "main"
        #expect(["a", "b", "c", "none"].map { ChatModel(id: $0, app: app).canTune } == [true, false, false, false])
    }

    /// Keys in the field while a list is open are the list's: ↓ and ↩ take its second row, and nothing is sent.
    @Test func aRowOfTheListGoesInTheField() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a", "codex")]
        let window = field(model, handle)
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.rows.count == 2 })
        text.doCommand(by: #selector(NSResponder.moveDown(_:)))
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string == "/init " && model.draft.text == "/init " && handle.list?.isOpen == false)
        // ⎋ closes the list and leaves the words, until another word is typed.
        text.string = ""
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.isOpen == true })
        text.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        text.insertText("i", replacementRange: NSRange(location: 1, length: 0))
        #expect(text.string == "/i" && handle.list?.isOpen == false)
    }

    /// The list stands over the field, not on it: a row is hit above the words, and the words are still hit.
    @Test func theListStandsOverTheField() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a", "codex")]
        let window = field(model, handle), view = try #require(window.contentView)
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.isOpen == true })
        view.layoutSubtreeIfNeeded()
        let words = text.convert(text.bounds, to: nil)
        let list = try #require(view.allSubviews(of: NSScrollView.self).first { !text.isDescendant(of: $0) })
        #expect(list.convert(list.bounds, to: nil).minY >= words.maxY)
    }

    /// ⌘V asks the pane first, which takes files and pictures.
    @Test func aPasteIsOfferedToThePane() throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a")]
        var asked = 0
        handle.paste = { _ in
            asked += 1
            return true
        }
        let window = field(model, handle)
        let text = try #require(window.firstResponder as? NSTextView)
        text.paste(nil)
        #expect(asked == 1 && text.string.isEmpty && text.acceptableDragTypes.isEmpty)
    }

    private func field(_ model: ChatModel, _ handle: ChatField.Handle) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: ChatFoot(model: model, field: handle))
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        handle.focus()
        return window
    }
}
