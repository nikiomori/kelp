import AppKit
import Core
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private typealias Turn = SessionConversation.Turn
private let french = "La file d’attente était bloquée. **Les tests passent**, voir `Queue.swift`."

/// Says each line in capitals, which stands for another language, and leaves code as it is, as macOS does.
private let capitals: ChatTranslation.Translator = { lines, _ in
    lines.map { line in
        line.runs.reduce(into: AttributedString()) { whole, run in
            let words = String(line[run.range].characters)
            let code = run.inlinePresentationIntent?.contains(.code) == true
            whole += AttributedString(code ? words : words.uppercased(), attributes: run.attributes)
        }
    }
}

/// `text` as Markdown without its marks for blocks.
private func line(_ text: String) throws -> AttributedString {
    try #require(ChatMarkdown.blocks(text).first?.texts.first)
}

/// Into the first of the Mac's languages that the message isn't in, with no region, which the translator may not know.
@Test(
    arguments: [
        ("The queue is fixed and all the tests pass.", ["en-US", "ru-US"], "en-ru"),
        ("Очередь починена, все тесты проходят.", ["en-UA", "ru-UA"], "ru-en"), ("Готово", ["en", "ru"], "ru-en"),
        (french, ["en-US", "ru-US"], "fr-en"), ("The queue is fixed.", ["en-US", "en-GB"], nil),
        ("The queue is fixed.", ["zh-Hant-US", "en-US"], "en-zh-TW"), ("12:40", ["en", "ru"], nil)
    ] as [(String, [String], String?)])
func theLanguageIsTheFirstOfTheMacsThatTheMessageIsNotIn(text: String, mine: [String], pair: String?) {
    let found = ChatTranslation.pair(ChatMarkdown.blocks(text), mine)
    #expect(found.map { $0.from.minimalIdentifier + "-" + $0.to.minimalIdentifier } == pair)
}

/// There is a button only when there is something to do.
@Test(arguments: [
    ("The queue is fixed.", ["en-US", "ru-US"], true), ("The queue is fixed.", ["en-US"], false),
    (french, ["en-US"], true), ("`Queue.swift` 12", ["en", "ru"], false), ("```\nlet a = 1\n```", ["en", "ru"], false)
])
func aMessageWithNothingToTranslateOffersNone(text: String, mine: [String], offered: Bool) {
    #expect(ChatTranslation.offered(ChatMarkdown.blocks(text), mine) == offered)
}

/// What macOS gave for these lines: the words are right and the marks a few letters off.
@Test func marksGoBackWhereTheyBelong() throws {
    typealias Piece = (text: String, intent: InlinePresentationIntent)
    func came(_ pieces: [Piece]) -> AttributedString {
        pieces.reduce(into: AttributedString()) {
            var piece = AttributedString($1.text)
            if !$1.intent.isEmpty { piece.inlinePresentationIntent = $1.intent }
            $0 += piece
        }
    }
    func shown(_ text: AttributedString) -> String { ChatMarkdown.source([.text(text, heading: nil)]) }
    let code = came([
        ("Жирный", .stronglyEmphasized), (": затем ", []), (" cod", .code), ("e ", []), (",  more co", .code),
        ("de  и текста.", [])
    ])
    #expect(
        shown(ChatTranslation.mended(code, as: try line("**Bold**: then `code`, `more code` and text.")))
            == "**Жирный**: затем `code`, `more code` и текста.")
    let calls = came([
        ("retry ", .code), (" сейчас сначала вызывает", []), ("  release", .code), ("() , зат", []),
        ("ем  enque", .code), ("ue() .", [])
    ])
    #expect(
        shown(ChatTranslation.mended(calls, as: try line("`retry` now calls `release()` first, then `enqueue()`.")))
            == "`retry` сейчас сначала вызывает `release()`, затем `enqueue()`.")
    // French has a space there.
    let french = came([("Vraiment ? Oui.", [])])
    #expect(shown(ChatTranslation.mended(french, as: try line("Really? Yes."))) == "Vraiment ? Oui.")
    // A short name isn't found inside a word.
    let short = came([("Say what  a  is for.", [])])
    #expect(shown(ChatTranslation.mended(short, as: try line("Dis à quoi sert `a`."))) == "Say what `a` is for.")
    let run = came([("Затем ", []), ("и запустит", .emphasized), ("е его.", [])])
    #expect(shown(ChatTranslation.mended(run, as: try line("Then *run* it."))) == "Затем *и запустите* его.")
    // A piece of code that didn't come back: the line stays in its own language.
    let lost = try line("Open `a.swift` first.")
    #expect(ChatTranslation.mended(came([("Откройте а.свифт", [])]), as: lost) == lost)
}

private let page = """
    ## What changed

    The queue is **fixed**, see `Queue.swift` and [the notes](https://example.com/a).

    - One, with `code`
        - Inside *it*
    - Two

    1. First
    2. Second

    > Said before
    >
    > - there

    > [!WARNING]
    > Not yet

    - [x] Done
    - [ ] Left

    ![Files waiting](<out/a b.png>)

    - ![Before](<a.png>)
    - After

    ```swift
    let a = 1
    ```

    | Team | People |
    | --- | --- |
    | Sales | 4 |
    """

/// Lists, tables, headings and code stand as they did, and Copy gives them back as Markdown.
@Test func theLayoutStaysAndIsCopied() async throws {
    let blocks = ChatMarkdown.blocks(page), pair = try #require(ChatTranslation.pair(blocks, ["ru"]))
    #expect(ChatMarkdown.source(blocks) == page)
    let known = try await ChatTranslation.learn(ChatTranslation.sentences(blocks), pair, by: capitals)
    let said = ChatTranslation.told(blocks, known)
    #expect(said.count == blocks.count)
    #expect(said.map(\.words)[1] == "THE QUEUE IS FIXED, SEE Queue.swift AND THE NOTES.")
    #expect(said.contains(.code("let a = 1", language: "swift")))
    #expect(ChatMarkdown.source(said).contains("- ONE, WITH `code`\n    - INSIDE *IT*\n- TWO"))
    #expect(ChatMarkdown.source(said).contains("| TEAM | PEOPLE |\n| --- | --- |\n| SALES | 4 |"))
}

@MainActor private func chat(_ translator: @escaping ChatTranslation.Translator) -> ChatModel {
    _ = NSApplication.shared   // a failure's banner looks for a window
    let model = ChatModel(id: "a", app: BareApp().app)
    model.translator = translator
    return model
}

@MainActor @Test func aTranslationStandsInForItsMessage() async throws {
    let model = chat(capitals), answer = Turn(id: "t", role: .agent, text: french)
    await model.translate(answer)
    let shown = try #require(model.translation(of: answer)?.blocks)
    #expect(ChatMarkdown.source(shown).contains("**LES TESTS PASSENT**, VOIR `Queue.swift`."))
    // Find looks through what is shown.
    let english = ["t": ChatMarkdown.blocks("The queue was stuck.\n\nThe tests pass.")]
    // Now in the Mac's only language, it can still be turned back.
    #expect(model.canTranslate(answer, english["t"] ?? [], ["en"]))
    #expect(ChatFound.spots([answer], "tests pass.", translated: english) == [ChatSpot(turn: "t", block: 1)])
    #expect(ChatFound.spots([answer], "bloquée", translated: english).isEmpty)
    // More words of the agent's: they show as they are.
    var more = answer
    more.text += " Et voilà."
    #expect(model.translation(of: more) == nil)
    model.toggleTranslation(of: answer)
    #expect(model.translation(of: answer) == nil)
}

/// The user's own words are no Markdown, and what was sent with them isn't theirs.
@MainActor @Test func theUsersOwnMessageIsTranslatedAsTyped() async throws {
    let model = chat(capitals)
    let sent = Turn(
        id: "u", role: .user, text: "Répare la file.\n# puis *vérifie* les tests\n\n" + CommentSend.heading + "\n- a:1")
    await model.translate(sent)
    #expect(model.translation(of: sent)?.blocks?.map(\.words) == ["RÉPARE LA FILE.\n# PUIS *VÉRIFIE* LES TESTS"])
}

/// macOS asks to download a language once; what waited for it is translated after, or shows as it was.
@MainActor @Test(arguments: [nil, CocoaError(.userCancelled)] as [CocoaError?])
func aLanguageThatIsNotThereIsAskedFor(refused: CocoaError?) async throws {
    let model = chat({ _, _ in throw ChatTranslation.Missing() }), answer = Turn(id: "t", role: .agent, text: french)
    await model.translate(answer)
    let wanted = try #require(model.wantsLanguages)
    #expect(wanted.turn == answer && model.translation(of: answer)?.blocks == nil)
    model.translator = capitals
    await model.languagesCame(wanted, refused)
    #expect(model.wantsLanguages == nil)
    #expect((model.translation(of: answer)?.blocks != nil) == (refused == nil))
}

@MainActor @Test func aFailedTranslationLeavesTheOriginal() async {
    let model = chat({ _, _ in throw CocoaError(.featureUnsupported) })
    let answer = Turn(id: "t", role: .agent, text: french)
    await model.translate(answer)
    #expect(model.translations.isEmpty && model.wantsLanguages == nil)
}

/// The button pressed again before the translation came: it doesn't come later either.
@MainActor @Test func theOriginalAskedForMeanwhileStays() async {
    let (gate, held) = AsyncStream<Void>.makeStream()
    let model = chat({ lines, pair in
        for await _ in gate {}
        return try await capitals(lines, pair)
    })
    let answer = Turn(id: "t", role: .agent, text: french), work = Task { await model.translate(answer) }
    while model.translation(of: answer) == nil { await Task.yield() }
    model.toggleTranslation(of: answer)
    held.finish()
    await work.value
    #expect(model.translations.isEmpty)
}

/// While a text is written it shows up to its last whole sentence that is translated, and never a word of the original.
@Test(arguments: [
    // what is written, how many of its sentences are translated, whether it goes on, what shows
    ("One is done. Two is", 9, true, "ONE IS DONE."), ("One is done. Two is", 9, false, "ONE IS DONE. TWO IS"),
    ("One is done. Two is done. Three", 1, true, "ONE IS DONE."), ("One is", 9, true, ""),
    ("One.\n\n- Two is done. Three\n- Four", 9, true, "ONE.\n\n- TWO IS DONE. THREE"),
    ("One.\n\n- Two is done. Three\n- Four", 1, true, "ONE."),
    ("See `Queue.sw", 9, true, ""), ("One.\n\n```\nlet a", 9, true, "ONE.\n\n```\nlet a\n```"),
    ("One.\n\n> Two. Three.\n>\n> Four", 2, true, "ONE.\n\n> TWO."),
    ("One two.\nThree four. `five`", 9, false, "ONE TWO. THREE FOUR. `five`")
])
func wordsShowSentenceBySentence(text: String, translated: Int, open: Bool, shown: String) async throws {
    let blocks = ChatMarkdown.blocks(text),
        pair = ChatTranslation.Pair(from: .init(identifier: "en"), to: .init(identifier: "ru"))
    let sentences = ChatTranslation.sentences(blocks).prefix(translated)
    let known = try await ChatTranslation.learn(Array(sentences), pair, by: capitals)
    #expect(ChatMarkdown.source(ChatTranslation.told(blocks, known, open: open)) == shown)
}

/// A chat with its switch on. `asked` counts the sentences sent to the translator.
@MainActor private final class Reading {
    let app = BareApp().app, model: ChatModel
    var asked: [String] = []

    init(_ turns: [Turn], fails: Error? = nil) {
        _ = NSApplication.shared
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        model = ChatModel(id: "a", app: app)
        model.reads = .init(identifier: "ru")
        model.translator = { [weak self] lines, pair in
            await self?.took(lines)
            if let fails { throw fails }
            return try await capitals(lines, pair)
        }
        model.show(.init(turns: turns, more: false, known: true))
        for turn in turns { model.shows(turn, true) }
    }
    private func took(_ lines: [AttributedString]) { asked += lines.map { String($0.characters) } }
    func shown(_ turn: Turn) -> String? { model.translation(of: turn)?.blocks.map(ChatMarkdown.source) }
}
private let first = Turn(id: "1", role: .agent, text: "The queue was stuck because of a lost connection.")
private let second = Turn(id: "2", role: .agent, text: "Now all of the tests pass again.")

@MainActor @Test func theSwitchTranslatesWhatTheAgentWroteAndIsKept() async throws {
    let asked = Turn(id: "u", role: .user, text: "Why is the queue stuck?")
    let russian = Turn(id: "r", role: .agent, text: "Очередь починена, все тесты проходят.")
    var printed = Turn(id: "p", role: .agent, text: "The context is half full.")
    printed.printed = .plain
    let folded = Turn(id: "f", role: .agent, text: "This one is out of sight for now.")
    let chat = Reading([asked, first, russian, printed, folded, second])
    chat.model.shows(folded, false)
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.shown(first) != nil && chat.model.translating == nil })
    #expect(chat.shown(first) == first.text.uppercased() && chat.shown(second) == second.text.uppercased())
    #expect(chat.asked == [second.text, first.text])   // the newest first, and nothing else
    #expect(ChatModel(id: "a", app: chat.app).translates && !ChatModel(id: "b", app: chat.app).translates)
    // Its work is opened.
    chat.model.shows(folded, true)
    #expect(try await waitFor(5) { chat.shown(folded) == folded.text.uppercased() })
    // One text's original comes back, and stays.
    chat.model.toggleTranslation(of: first)
    chat.model.translateAll()
    #expect(try await waitFor(5) { chat.model.translating == nil })
    #expect(chat.shown(first) == nil && chat.shown(second) != nil)
    chat.model.translate(all: false)
    #expect(chat.model.translations.isEmpty && !ChatModel(id: "a", app: chat.app).translates)
}

/// A chat started after the switch was put on in another opens translated, and keeps that whatever is chosen elsewhere
/// later. Chats from before stay as they were.
@MainActor @Test func aNewChatOpensAsTheSwitchWasLastPut() {
    let chat = Reading([first]), app = chat.app
    func started(_ id: String, _ after: TimeInterval) {
        app.sessions.append(
            Session(
                id: id, worktreeId: "w", cwd: "/p", command: "claude", agent: "claude",
                createdAt: Date().addingTimeInterval(after)))
    }
    func opens(_ id: String) -> Bool { ChatModel(id: id, app: app).translates }
    started("before", -60)
    started("new", 60)
    started("later", 120)
    #expect(!opens("new"))   // nobody has put it on
    chat.model.translate(all: true)
    #expect(!opens("before") && opens("new"))
    chat.model.translate(all: false)
    #expect(!opens("later") && opens("new") && !opens("a"))
    // Off in the new chat stays off there.
    chat.model.translate(all: true)
    ChatModel(id: "new", app: app).translate(all: false)
    #expect(!opens("later"))
}

/// A new text goes on in the translation it had while it was written, with no word of its original in between, and
/// nothing is translated twice.
@MainActor @Test func aNewTextNeverShowsItsOriginal() async throws {
    let chat = Reading([first])
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.shown(first) != nil && chat.model.translating == nil })
    let text = "The queue is fixed now. All the tests pass."
    chat.app.land(ConversationEvent(session: "a", version: "1", saying: text))
    #expect(ChatMarkdown.source(chat.model.told(text, open: true)).isEmpty)
    chat.model.translateAll()
    #expect(try await waitFor(5) { chat.model.translating == nil })
    #expect(ChatMarkdown.source(chat.model.told(text, open: true)) == "THE QUEUE IS FIXED NOW.")
    let written = Turn(id: "2", role: .agent, text: text)
    chat.model.show(.init(turns: [first, written], more: false, known: true))
    #expect(chat.shown(written) == "THE QUEUE IS FIXED NOW.")
    chat.model.shows(written, true)
    #expect(try await waitFor(5) { chat.shown(written) == text.uppercased() })
    #expect(chat.asked == [first.text, "The queue is fixed now.", "All the tests pass."])
    // Read from further back: an older text shows its original until it is translated.
    let older = Turn(id: "0", role: .agent, text: "This is what was said before.")
    chat.model.show(.init(turns: [older, first, written], more: false, known: true))
    #expect(chat.model.translation(of: older) == nil)
}

/// Bold words are translated before the mark at their end is written.
@MainActor @Test func wordsAreTranslatedBeforeTheirMarkIsClosed() async throws {
    let chat = Reading([first]), text = "**The queue is fixed now. All the te"
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.shown(first) != nil && chat.model.translating == nil })
    chat.app.land(ConversationEvent(session: "a", version: "1", saying: text))
    chat.model.translateAll()
    #expect(try await waitFor(5) { chat.model.translating == nil })
    #expect(ChatMarkdown.source(chat.model.told(text, open: true)) == "**THE QUEUE IS FIXED NOW.**")
}

/// So is a thought while it comes, as far as it shows.
@MainActor @Test func aThoughtIsTranslatedAsItComes() async throws {
    let chat = Reading([first]), text = "The slot has to be freed first. Then the file goes"
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.shown(first) != nil && chat.model.translating == nil })
    #expect(chat.model.told(thought: text) == "")
    chat.model.thoughtInSight = text
    chat.model.translateAll()
    #expect(try await waitFor(5) { chat.model.translating == nil })
    #expect(chat.model.told(thought: text) == "THE SLOT HAS TO BE FREED FIRST.")
    chat.model.translate(all: false)
    #expect(chat.model.told(thought: text) == text)
}

/// It can't translate: all shows as it was written, and it doesn't ask again and again.
@MainActor @Test func aSwitchThatCannotTranslateShowsTheOriginals() async throws {
    let chat = Reading([first], fails: CocoaError(.featureUnsupported))
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.model.stuck })
    chat.model.show(.init(turns: [first, second], more: false, known: true))
    chat.model.shows(second, true)
    #expect(chat.model.translations.isEmpty && chat.asked.count == 1)
    #expect(ChatMarkdown.source(chat.model.told(second.text, open: true)) == second.text)
}

/// The languages aren't on this Mac yet. Without them the switch goes back off.
@MainActor @Test(arguments: [true, false]) func theSwitchAsksForItsLanguages(refused: Bool) async throws {
    let chat = Reading([first], fails: ChatTranslation.Missing())
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.model.wantsLanguages != nil })
    let wanted = try #require(chat.model.wantsLanguages)
    chat.model.translator = capitals
    await chat.model.languagesCame(wanted, refused ? CocoaError(.userCancelled) : nil)
    #expect(chat.model.translates != refused)
    #expect(try await waitFor(5) { (chat.shown(first) != nil) == !refused })
}

@Test(
    arguments: [
        (["en-US", "ru-US"], "ru"), (["de-DE", "en-US"], "de"), (["en-US", "en-GB"], nil), (["zh-Hant-US"], "zh")
    ] as [([String], String?)])
func aChatIsReadInTheMacsLanguageThatIsNotEnglish(mine: [String], language: String?) {
    #expect(ChatTranslation.reading(mine)?.languageCode?.identifier == language)
}

/// A chat in a window that is never shown, and what clicks in it go to.
@MainActor private struct Clicked {
    let host: ChatHost, window: NSWindow
    init(_ model: ChatModel, _ app: AppModel) {
        host = ChatHost(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        host.sizingOptions = []
        window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }
    /// The views its words are in, from top to bottom: text fields in Kelp, and SwiftUI's own in a program that is
    /// linked with a later SDK, as the tests may be.
    var texts: [NSView] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        host.layoutSubtreeIfNeeded()
        return all(host).filter {
            $0.className.hasSuffix("SelectionTextField") || $0.className.contains("TextInteractionView")
        }
        .sorted { $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY }
    }
    /// What a click goes to, and the menu it opens.
    func click(_ type: NSEvent.EventType, at spot: NSPoint) throws -> (hit: NSView?, menu: [NSMenuItem]) {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        Builtins.currentEvent = { event }
        let hit = host.hitTest(spot)
        // A view with no menu of its own leaves the click to the one that it is in.
        let menu = hit.flatMap { sequence(first: $0, next: \.superview).lazy.compactMap { $0.menu(for: event) }.first }
        return (hit, menu?.items ?? [])
    }
    /// Selects all the words of `text`, one of its `texts`, as a click and ⌘A do.
    func selectAll(_ text: NSView) {
        if let field = text as? NSTextField { return field.selectText(nil) }
        window.makeFirstResponder(text)
        window.firstResponder?.tryToPerform(#selector(NSText.selectAll(_:)), with: nil)
    }
}

extension OneAtATime {
    /// The menu of an answer comes wherever on it the click is: on its words, beside them, between two blocks, on the
    /// line under it, and on code, which has its own first.
    @Test func anAnswersMenuComesAnywhereOnIt() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .done)]
        var turn = Turn(id: "t", role: .agent, text: "It waits.\n\n```\nretry()\n```")
        turn.ended = Date()
        model.show(.init(turns: [turn], more: false, known: true))
        let was = Builtins.currentEvent, chat = Clicked(model, app)
        defer { Builtins.currentEvent = was }
        try #require(try await waitFor(5) { chat.texts.count == 2 })
        let words = chat.texts[0], code = chat.texts[1]
        func titles(_ view: NSView, _ x: CGFloat, _ y: CGFloat) throws -> [String] {
            let spot = view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
            return try chat.click(.rightMouseDown, at: spot).menu.map(\.title)
        }
        let middle = words.bounds.midY, under = code.bounds.height
        let places: [(CGFloat, CGFloat)] = [(20, middle), (300, middle), (300, words.bounds.height + 5)]
        for (x, y) in places { #expect(try titles(words, x, y).first == "Copy Answer") }
        #expect(try titles(code, 300, under + 25).first == "Copy Answer")
        #expect(try titles(code, 20, code.bounds.midY).prefix(2) == ["Copy Code", "Copy Answer"])
        // In Kelp the words are in a field that has a menu of its own.
        let field = NSTextField(labelWithString: "It waits."), text = NSMutableAttributedString(string: "It waits.")
        text.addAttribute(.link, value: URL(filePath: "/p/a.swift"), range: NSRange(location: 3, length: 5))
        (field.isSelectable, field.attributedStringValue) = (true, text)
        field.frame = words.convert(words.bounds, to: chat.host)
        chat.host.addSubview(field)
        #expect(try titles(field, 5, field.bounds.midY).first == "Copy Answer")
        let onLink = text.attributedSubstring(from: NSRange(location: 0, length: 6)).size().width
        #expect(try titles(field, onLink, field.bounds.midY).prefix(4) == ["Open", "Copy Path", "", "Copy Answer"])
        field.selectText(nil)
        #expect(
            try titles(field, onLink, field.bounds.midY).prefix(5) == [
                "Copy", "Ask Aside", "Quote in Message", "", "Copy Answer"
            ])
    }

    /// A right-click on a message's words opens the chat's menu, not the text's. With words selected what can be done
    /// with them comes first, and a plain click still selects.
    @Test(arguments: [true, false]) func rightClickOnTheWordsTranslates(mine: Bool) async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        model.translator = capitals
        let turn = Turn(id: "t", role: mine ? .user : .agent, text: "La file d’attente était bloquée hier.")
        model.show(.init(turns: [turn], more: false, known: true))
        let was = Builtins.currentEvent, chat = Clicked(model, app)
        defer { Builtins.currentEvent = was }
        /// The words, and what a click on them goes to.
        func click(_ type: NSEvent.EventType) throws -> (text: NSView, hit: NSView?, menu: [NSMenuItem]) {
            let text = try #require(chat.texts.first)
            let (hit, menu) = try chat.click(type, at: text.convert(NSPoint(x: 20, y: text.bounds.midY), to: nil))
            return (text, hit, menu)
        }
        let edit = mine ? ["Edit"] : []
        #expect(try await waitFor(5) { (try? click(.rightMouseDown).menu.count) == 2 + edit.count })
        let menu = try click(.rightMouseDown).menu
        #expect(menu.map(\.title) == ["Copy", "Translate"] + edit)
        menu.last?.menu?.performActionForItem(at: 1)
        #expect(try await waitFor(5) { model.translation(of: turn)?.blocks != nil })
        #expect(
            try await waitFor(5) { try click(.rightMouseDown).menu.map(\.title) == ["Copy", "Show Original"] + edit })
        let plain = try click(.leftMouseDown)
        #expect(plain.hit === plain.text)
        chat.selectAll(plain.text)
        #expect(
            try await waitFor(5) {
                try click(.rightMouseDown).menu.map(\.title) == [
                    "Copy", "Ask Aside", "Quote in Message", "", "Show Original"
                ] + edit
            })
        let about = try click(.rightMouseDown).menu
        NSApp.sendAction(try #require(about[1].action), to: about[1].target, from: about[1])
        #expect(model.aside?.quote == turn.text.uppercased())   // the words as they show, translated
    }
}

/// The steps of its plan and what its agents reported are in no message, and show translated as its messages do: in
/// their original until all of one is.
@MainActor @Test func thePlanAndTheAgentsWordsAreTranslatedToo() async throws {
    let chat = Reading([first]), step = AttributedString("Put a failed file back at the front")
    let report = ChatMarkdown.blocks("The second retry should wait. Four seconds are enough.")
    let russian = AttributedString("Проверить очередь на медленной сети")
    for line in [step, russian] { chat.model.sees([.text(line, heading: nil)]) }
    chat.model.sees(report)
    #expect(chat.asked.isEmpty && chat.model.said(step) == step)   // the switch is off
    chat.model.translate(all: true)
    #expect(try await waitFor(5) { chat.model.translating == nil && chat.model.inSight.isEmpty })
    #expect(String(chat.model.said(step).characters) == "PUT A FAILED FILE BACK AT THE FRONT")
    #expect(ChatMarkdown.source(chat.model.said(report)) == ChatMarkdown.source(report).uppercased())
    #expect(chat.model.said(russian) == russian)
    let half = ChatMarkdown.blocks("The second retry should wait. This is new.")
    #expect(chat.model.said(half) == half)
    chat.model.translate(all: false)
    #expect(chat.model.said(step) == step)
}
