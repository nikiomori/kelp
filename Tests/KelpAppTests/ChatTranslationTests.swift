import AppKit
import Core
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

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
    let said = try await ChatTranslation.translated(blocks, pair, by: capitals)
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

extension OneAtATime {
    /// A right-click on a message's words opens the chat's menu, not the text's. With words selected it is the text's,
    /// so its Copy takes them, and a plain click still selects.
    @Test(arguments: [true, false]) func rightClickOnTheWordsTranslates(mine: Bool) async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        model.translator = capitals
        let turn = Turn(id: "t", role: mine ? .user : .agent, text: "La file d’attente était bloquée hier.")
        model.show(.init(turns: [turn], more: false, known: true))
        let host = ChatHost(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let was = Builtins.currentEvent
        defer { Builtins.currentEvent = was }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        /// The words, and what a click on them goes to.
        func click(_ type: NSEvent.EventType) throws -> (text: NSView, hit: NSView?, menu: [NSMenuItem]) {
            host.layoutSubtreeIfNeeded()
            let text = try #require(all(host).first { $0.className.contains("TextInteractionView") })
            let spot = text.convert(NSPoint(x: 20, y: text.bounds.midY), to: nil)
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            Builtins.currentEvent = { event }
            let hit = host.hitTest(spot)
            return (text, hit, hit?.menu(for: event)?.items ?? [])
        }
        #expect(try await waitFor(5) { (try? click(.rightMouseDown).menu.count) == 2 })
        let menu = try click(.rightMouseDown).menu
        #expect(menu.map(\.title) == ["Copy", "Translate"])
        menu.last?.menu?.performActionForItem(at: 1)
        #expect(try await waitFor(5) { model.translation(of: turn)?.blocks != nil })
        #expect(try await waitFor(5) { try click(.rightMouseDown).menu.map(\.title) == ["Copy", "Show Original"] })
        let plain = try click(.leftMouseDown)
        #expect(plain.hit === plain.text)
        window.makeFirstResponder(plain.text)
        plain.text.perform(#selector(NSText.selectAll(_:)), with: nil)
        #expect(
            try await waitFor(5) {
                let selected = try click(.rightMouseDown)
                return selected.hit === selected.text
            })
    }
}
