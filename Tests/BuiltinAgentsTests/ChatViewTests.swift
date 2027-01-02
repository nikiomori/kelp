import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing
import WorkbenchKit
import os

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// A Claude Code or Codex chat as Kelp draws it: its words laid out, which view it opens in, what it asks, and the
// switch in its strip.

/// The blocks an answer is laid out in, one line each: a kind, and its plain text.
private func laidOut(_ markdown: String, open: Bool = false) -> [String] {
    func lines(_ block: ChatMarkdown.Block) -> String {
        func plain(_ text: AttributedString) -> String { String(text.characters) }
        return switch block {
        case .text(let text, let heading): heading.map { "h\($0) " + plain(text) } ?? "p " + plain(text)
        case .item(let text, let mark, let depth): "\(depth) \(mark ?? "-") " + plain(text)
        case .quote(let blocks, let note): (note?.rawValue ?? "") + "> " + blocks.map(lines).joined(separator: " / ")
        case .picture(let text, let path, let mark, let depth):
            "\(depth) \(mark.map { $0 + " " } ?? "")picture \(plain(text)) \(path)"
        case .code(let text, let language): "```\(language ?? "") " + text
        case .rule: "---"
        case .table(let rows): rows.map { $0.map(plain).joined(separator: "|") }.joined(separator: "/")
        }
    }
    return ChatMarkdown.blocks(markdown, open: open).map(lines)
}

@Test(arguments: [
    ("One **bold** and `code`.\n\nTwo.", ["p One bold and code.", "p Two."]),
    ("## Title\ntext", ["h2 Title", "p text"]),
    ("- a\n- b\n  1. c\n  2. d", ["1 • a", "1 • b", "2 1. c", "2 2. d"]),
    ("1. a\n\n   more\n2. b", ["1 1. a", "1 - more", "1 2. b"]),
    ("```swift\nlet a = 1\n\nlet b = 2\n```", ["```swift let a = 1\n\nlet b = 2"]),
    ("```4:5:Sources/my cart.py\na\n```", ["```py a"]),   // lines of a file, as Cursor shows them
    ("> said\n\n---\n\nafter", ["> p said", "---", "p after"]),
    ("- [x] `a` b\n- [X] c\n- [ ] d\n- [x](https://e.f)", ["1 [x] a b", "1 [x] c", "1 [ ] d", "1 • x"]),
    ("[x] a\n\n1. [ ] b", ["p [x] a", "1 1. [ ] b"]),   // no task of a list, and one of a numbered list
    ("> a\n>\n> - b\n>   - [ ] c\n>\n> ```\n> d\n> ```\n\ne", ["> p a / 1 • b / 2 [ ] c / ``` d", "p e"]),
    ("> a\n> > b\n>\n> c\n\nd\n\n> e", ["> p a / > p b / p c", "p d", "> p e"]),
    ("> [!WARNING]\n> a **b**", ["warning> p a b"]),
    ("> [!note] a\n\n> [!TIP]\n>\n> - b", ["note> p a", "tip> 1 • b"]),
    ("> [!CAUTION]\n\n> [!OTHER] a\n\n> [!TIP]s", ["caution> ", "> p [!OTHER] a", "> p [!TIP]s"]),
    ("a ![b](c%20d.png) e\n![f](/g.png)", ["p a ", "0 picture b c d.png", "p  e ", "0 picture f /g.png"]),
    ("![](a/b.png)\n![c](d.png)", ["0 picture b.png a/b.png", "0 picture c d.png"]),
    ("- a\n  ![b](c.png)\n- ![d](e.png)", ["1 • a ", "1 picture b c.png", "1 • picture d e.png"]),
    ("- ![a](https://b.c/d.png)\n- e", ["1 • a", "1 • e"]),
    ("> ![a](b.png)", ["> 0 picture a b.png"]),
    // A path as it is, spaces and all.
    ("![a](/b/my c (1).png)\n![d](e f.png \"g\")", ["0 picture a /b/my c (1).png", "0 picture d e f.png"]),
    ("`![a](b c.png)` [1](see the note) f[0](a, b.c)", ["p ![a](b c.png) [1](see the note) f[0](a, b.c)"]),
    ("5~10 min, or 20~30 `~a` ~~b~c~~", ["p 5~10 min, or 20~30 ~a b~c"]),
    ("```\n~a [b](/c d.e)\n```", ["``` ~a [b](/c d.e)"]),
    ("![a](https://b.c/d.png)\n\n# ![e](f.png)\n\n|![g](h.png)|\n|-|", ["p a", "h1 e", "g"]),
    ("|a|b|c|\n|-|-|-|\n|1||3|", ["a|b|c/1||3"]),   // an empty cell keeps its column
    ("", [])
])
func anAnswerIsLaidOutInBlocks(markdown: String, blocks: [String]) { #expect(laidOut(markdown) == blocks) }

/// Answers that are still written, as they are laid out.
private let written: [(markdown: String, blocks: [String])] = [
    ("It **frees", ["p It frees"]), ("It **", ["p It"]), ("It **frees*", ["p It frees"]), ("Run `", ["p Run"]),
    ("**Now `make", ["p Now make"]), ("See [the no", ["p See the no"]), ("[`a.py`](b", ["p a.py"]),
    ("a ![A chart](a.p", ["p a"]), ("Two things\n-", ["p Two things"]), ("Two things\n- [x", ["p Two things"]),
    ("Files:\n| a | b |\n|--", ["p Files:"]), ("Files:\n| a | b |\n|--|--|\n", ["p Files:", "a|b"]),
    ("2 * 3 is", ["p 2 * 3 is"]), ("`a[0", ["p a[0"]), ("a\n1234567890123456", ["p a 1234567890123456"]),
    ("```\na **b\n-", ["``` a **b\n-"])
]

/// What a mark is for may not be there yet, and what looks like one may be none.
@Test(arguments: written) func anAnswerStillWrittenIsLaidOut(markdown: String, blocks: [String]) {
    #expect(laidOut(markdown, open: true) == blocks)
}

/// Letter by letter an answer never shows a mark, nor for a moment a heading that isn't one.
@Test func anAnswerShowsNoMarksAsItIsWritten() {
    let answer = """
        ## The queue

        It **frees the slot** first, as `Queue.swift` says in [the *short* notes](https://a.b/c).
        - one
        - [ ] two is `open`
          1. **three**

        Results:
        | Name | Took |
        |------|------|
        | `one` | [12](d.md) |

        > ![A chart](a.png)
        """
    for end in answer.indices {
        let blocks = ChatMarkdown.blocks(String(answer[..<end]), open: true)
        let marks = blocks.flatMap(\.texts).map { String($0.characters) }.filter { $0.contains(/[*`\[\]|#]|a\.b|\.md/) }
        #expect(marks.isEmpty)
        for case .text(let text, .some) in blocks { #expect("The queue".hasPrefix(String(text.characters))) }
    }
    #expect(laidOut(answer, open: true) == laidOut(answer))
}

@Test(arguments: [
    ("![a](https://b.c/d.png)", "https://b.c/d.png"), ("[![a](https://b.c/d.png)](https://e.f)", "https://e.f")
])
func aPictureOnTheWebIsALink(markdown: String, link: String) {
    let runs = ChatMarkdown.blocks(markdown).flatMap(\.texts).flatMap { Array($0.runs) }
    #expect(runs.map(\.link?.absoluteString) == [link] && runs.allSatisfy { $0.imageURL == nil })
}

/// A link keeps its address, and only `~~` strikes words out.
@Test(arguments: [
    ("[a](/b/my c.swift:12)", "/b/my%20c.swift:12"), ("[a](My App/c.md)", "My%20App/c.md"), ("[a](/a b )", "/a%20b"),
    ("~~[a](~/b~c.md)~~ 5~10", "~/b~c.md"), ("20~[a](https://b.c/~d/)~", "https://b.c/~d/")
])
func aLinkKeepsItsAddress(markdown: String, link: String) {
    let runs = ChatMarkdown.blocks(markdown).flatMap(\.texts).flatMap { Array($0.runs) }
    #expect(runs.compactMap(\.link?.absoluteString) == [link])
    let struck = runs.filter { $0.inlinePresentationIntent?.contains(.strikethrough) == true }
    #expect(struck.count == (markdown.hasPrefix("~~") ? 1 : 0))
}

@Test(arguments: [
    ("Hello שלום", false), ("שלום Hello", true), ("1. «مرحبا»", true), ("Привет", false), ("こんにちは", false),
    ("12", false)
])
func wordsAreReadFromTheSideTheyStartOn(words: String, fromTheRight: Bool) {
    #expect(ChatWords.isRightToLeft(words) == fromTheRight)
}

private func chat(_ id: String, _ status: AgentStatus = .idle, agent: String = "claude", asks: String = "") -> Session {
    var s = Session(id: id, worktreeId: "w", cwd: "/p", command: agent, agent: agent, status: status)
    s.summary = asks
    return s
}

extension OneAtATime {
    /// Each chat keeps the view it was shown in, a new one opens in the view chosen last, and only the agents whose
    /// conversations Kelp reads have one.
    @Test func aChatOpensInTheViewItWasLeftIn() {
        let app = BareApp().app, views = ChatViews(app: app)
        app.sessions = [chat("a"), chat("b", agent: "codex"), chat("c", agent: "amp")]
        #expect(!views.isChat(app.sessions[0]))   // a terminal until the user chooses
        views.keep("a", chat: false)
        #expect(
            ["claude", "codex", "pi", "omp", "grok", "antigravity", "cursor", "muse", "fx", "hermes"].allSatisfy {
                ChatViews.draws(chat("e", agent: $0))
            }
        )
        views.choose("b", chat: true)
        #expect(app.sessions.map(views.isChat) == [false, true, false])
        app.sessions.append(chat("d"))
        #expect(views.isChat(app.sessions[3]))
        app.sessions.removeAll { $0.id == "b" }
        views.keep("d", chat: true)
        #expect(app.uiState[ChatViews.key]?["b"] == nil)   // a chat that is gone isn't kept
    }

    /// What the chat asks shows as its card, except a database change, which has a card of its own. A new question takes no click at once.
    @Test func aQuestionTakesNoClickUntilItHasBeenSeen() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [chat("a", .waiting, asks: "Which one?")]
        #expect(model.asks == .look)   // several questions, or more than one answer: only the terminal has them
        app.sessions = [chat("a", .waiting, asks: "Allow npm test?")]
        #expect(model.asks == .permission && !model.isArmed)
        await model.arm("Allow npm test?")
        #expect(model.isArmed)
        app.sessions[0].summary = "Allow rm -rf build?"   // another question under the pointer
        #expect(!model.isArmed)
        await model.arm("Allow rm -rf build?")
        app.sessions[0].questionId = "2"   // the next one, in the same words
        #expect(!model.isArmed)
        model.askedElsewhere = true
        #expect(model.asks == nil)
    }

    /// The second click of two answers nothing, on the card that has its answer or the one that came in its place.
    @Test func aSecondClickAnswersNothing() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [chat("a", .waiting, asks: "Allow npm test?")]
        app.sessions[0].questionId = "1"
        var given = 0
        model.showTerminal = { _ in given += 1 }   // nobody is there to take one
        await model.arm(model.card?.question)
        for answer in ["allow", "allow", "deny"] { model.answer(answer) }
        app.sessions[0].questionId = "2"
        model.answer("deny")
        app.sessions[0].questionId = "1"
        #expect(try await waitFor { given > 0 && model.isArmed })
        model.answer("allow")   // the first wasn't taken: it can be given again
        #expect(try await waitFor { given == 2 })
    }

    /// A chat with nothing in it is new until its agent has done a turn; after that its file is one Kelp can't read.
    @Test(arguments: [
        (AgentStatus.idle, "", false, false), (.idle, "Version flag", false, true),
        (.idle, "Version flag", true, false),   // named by hand before its first prompt
        (.done, "Version flag", true, true), (.working, "Version flag", false, false)
    ])
    func aChatWithNothingInItIsNewOrUnreadable(status: AgentStatus, title: String, byHand: Bool, unreadable: Bool) async
    {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var session = chat("a", status)
        (session.title, session.titleManual) = (title, byHand)
        app.sessions = [session]
        #expect(!model.unreadable)   // not looked yet
        await model.load()
        #expect(model.unreadable == unreadable)
    }

    /// What was said and the agent began no conversation with shows as a message on its way, once, until it is in one.
    @Test func whatWaitsShowsAsSent() {
        let model = ChatModel(id: "a", app: BareApp().app), said = "Look at the queue"
        var read = SessionConversation.Conversation(turns: [], more: false, known: false)
        read.waiting = [said]
        for _ in 0..<2 { model.show(read) }
        #expect(model.sent == [said])
        model.show(.init(turns: [.init(id: "1", role: .user, text: said)], more: false, known: true))
        #expect(model.sent.isEmpty)
    }

    /// A chat as its pane has it, in a window that is never shown.
    private func shown(asks: String = "") async throws -> (NSWindow, ChatHost) {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [chat("a", asks.isEmpty ? .idle : .waiting, asks: asks)]
        let view = ChatHost(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 600), styleMask: .titled, backing: .buffered,
            defer: false)
        view.sizingOptions = []   // as in a pane
        window.contentView = view
        #expect(try await waitFor(5) { model.loaded })
        view.layoutSubtreeIfNeeded()
        window.makeFirstResponder(nil)
        return (window, view)
    }

    /// A click on nothing in a chat puts the keys in its field, as a click on a terminal does: beside the field's one
    /// line of text, in a new chat, and in the scroll view of one that asks.
    @Test(arguments: [("", 14.0), ("", 300), ("Which colour?", 200)])
    func aClickAnywherePutsTheKeysInTheField(asks: String, height: CGFloat) async throws {
        let (window, view) = try await shown(asks: asks)
        #expect(!(window.firstResponder is NSTextView))
        let place = NSPoint(x: 250, y: height)
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: place, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        // To the view under it, as an active app's window sends it: a window in the background keeps the first one.
        let under = try #require(view.superview.flatMap { view.hitTest($0.convert(place, from: nil)) })
        under.mouseDown(with: click)
        #expect(window.firstResponder is NSTextView)
    }

    /// What is typed or pasted after a click on words of the page goes into the field, and ⌫ takes from it, all where
    /// the caret was: nothing selected there is replaced. The words keep the keys that are theirs.
    @Test(
        arguments: [
            ("a", [], true), ("Ш", .shift, true), ("v", .command, true), ("\u{7F}", [], true),
            ("c", .command, false), ("\u{F702}", [.shift, .function], false), ("\r", [], false)
        ] as [(String, NSEvent.ModifierFlags, Bool)])
    func whatIsTypedOverWordsGoesIntoTheField(typed: String, with: NSEvent.ModifierFlags, goes: Bool) async throws {
        let (window, view) = try await shown(), (field, editor, chosen) = try wordsTakeTheKeys(window, view)
        view.typed(try key(typed, with, in: window))
        #expect(window.firstResponder === (goes ? field : editor))
        #expect(field.selectedRange() == (goes ? NSRange(location: 7, length: 0) : chosen))
    }

    /// So do the keys themselves after a click on a link of an answer, which gave them to its words and selected none.
    @Test func aLinksClickLeavesTheKeysToTheField() async throws {
        let (window, view) = try await shown(), field = try wordsTakeTheKeys(window, view).field
        view.rootView.model.app.sessions = []   // nothing is opened here
        OpensLinks(model: view.rootView.model, field: view.rootView.field).open(URL(filePath: "/Retry.swift"))
        #expect(window.firstResponder === field && field.selectedRange() == NSRange(location: 7, length: 0))
    }

    /// While a message is being changed, that one takes what is typed over words of the page.
    @Test func whatIsTypedOverWordsGoesIntoTheMessageBeingChanged() async throws {
        let (window, view) = try await shown(), changed = ChatField.Handle()
        let prompt = StartPrompt(placeholder: "", accessibilityLabel: "Message")
        view.addSubview(prompt)
        changed.hold(prompt, ChatPicker(model: view.rootView.model, edits: true))
        view.rootView.field.changed = changed
        _ = try wordsTakeTheKeys(window, view)
        view.typed(try key("a", in: window))
        #expect((window.firstResponder as? NSView)?.isDescendant(of: prompt) == true)
        withExtendedLifetime(changed) {}
    }

    private func key(_ typed: String, _ with: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: with, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: 0))
    }

    /// Chooses a word in the field, and gives the keys to words of the page.
    private func wordsTakeTheKeys(_ window: NSWindow, _ view: ChatHost) throws -> (
        field: NSTextView, words: NSTextView, chosen: NSRange
    ) {
        view.rootView.field.focus()
        let field = try #require(window.firstResponder as? NSTextView), chosen = NSRange(location: 4, length: 3)
        field.string = "Try the queue"
        field.setSelectedRange(chosen)
        let words = NSTextField(wrappingLabelWithString: "Tried again")
        words.isSelectable = true
        view.addSubview(words)
        words.selectText(nil)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(!editor.isEditable)
        return (field, editor, chosen)
    }

    /// ↑ and ↓ go round the answers.
    @Test func theArrowsMoveTheAnswer() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [chat("a", .waiting, asks: "Which layout?")]
        #expect(!model.move(1))
        app.sessions[0].choices = ["Grid", "List"]
        #expect(model.move(-1) && model.chosen == 1)
        #expect(model.move(1) && model.chosen == 0)
    }

    /// ↩ in the empty field allows this one time where the agent's first answer allows it for good, as Grok's does. It
    /// says no where the agent's own Return would, as in Crush's form.
    @Test func returnAllowsThisTimeOnly() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [chat("a", .waiting, asks: "Tag the commit")]
        await model.arm("Tag the commit")
        app.sessions[0].choices = [   // may come after the question
            "Always allow: git tag", "Yes, proceed", "No, reject", "Never allow: git tag",
            "Yes, and don't ask again for anything (always-approve mode)"
        ]
        #expect(model.chosen == 1)
        #expect(model.move(-1) && model.chosen == 0)   // by the user's own hand
        await model.arm("Push it")
        #expect(model.chosen == 1)
        app.sessions[0].choices = ["Yes, and allow these permissions for this session", "No"]
        #expect(model.chosen == nil)
        #expect(model.move(1) && model.chosen == 0)
        await model.arm("Which layout?")
        #expect(model.move(-1) && model.chosen == 1)
        (app.sessions[0].choices, app.sessions[0].choiceAt) = (["Yes", "No"], 1)
        await model.arm("Delete the old files?")
        #expect(model.chosen == 1)
        #expect(model.move(1) && model.chosen == 0)
    }

    /// Words the agent didn't take aren't shown as sent, and the field gets them back.
    @Test func wordsNotTakenComeBack() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)   // no daemon to take them
        app.sessions = [chat("a")]
        #expect(await !model.send("Hi"))
        #expect(model.sent.isEmpty)
        #expect(await !model.send("  \n"))
    }

    /// A message that waits stays the same row as the one before it goes in, or another comes, so a press on it is
    /// neither lost nor taken for another's.
    @Test(arguments: [
        (["one", "two"], ["two"]), (["go on", "go on"], ["go on"]), (["one", "two"], ["one", "two", "three"])
    ])
    func aWaitingMessageKeepsItsRow(before: [String], after: [String]) {
        let was = ChatNext.rows(before), now = ChatNext.rows(after)
        #expect(was.map(\.text) == before && now.map(\.text) == after)
        #expect(Set((was.count > now.count ? was : now).map(\.id)).count == max(before.count, after.count))
        #expect(was.count { one in now.contains { $0 == one } } == min(before.count, after.count))
    }

    /// A chat on screen follows a new theme: whoever drew with the terminals' colour hears that it changed.
    @Test func aNewThemeReachesTheChatsColours() {
        let shared = NSApplication.shared, was = shared.appearance
        defer { shared.appearance = was }
        let app = BareApp().app
        app.settings.apply(["workbench.theme": .string("kelp.light")])
        app.themes.apply()
        let light = app.themes.terminalBackground
        let heard = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = app.themes.terminalBackground
        } onChange: {
            heard.withLock { $0 = true }
        }
        app.settings.apply(["workbench.theme": .string("kelp.dark")])
        app.themes.apply()
        #expect(heard.withLock { $0 } && app.themes.terminalBackground != light)
    }

    /// The chosen tab's control stands in the strip, whole, or as its small form when the strip is narrow.
    @Test func aStripShowsItsTabsControlAndMakesItSmall() {
        let strip = TabStrip(), wide = NSView(), narrow = NSView()
        strip.frame = NSRect(x: 0, y: 0, width: 700, height: 36)
        strip.control = TabControl(wide: wide, narrow: narrow)
        strip.layoutSubtreeIfNeeded()
        #expect(wide.isDescendant(of: strip) && !wide.isHidden && narrow.isHidden)
        strip.setFrameSize(NSSize(width: 240, height: 36))
        strip.layoutSubtreeIfNeeded()
        #expect(wide.isHidden && !narrow.isHidden)
        strip.control = nil
        #expect(wide.superview == nil && narrow.superview == nil)
    }
}
