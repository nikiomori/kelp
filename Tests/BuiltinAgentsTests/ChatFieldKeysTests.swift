import Agents
import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The keys of a chat's field beyond its words: a list goes on, ⇧⇥ goes to the next mode, Page Up and Page Down go
// through the conversation, "@" finds folders too, and what a stopped agent kept is in the field again.

/// What is offered after "@" in a small project, a folder with its "/".
private let paths = [
    "README.md", "Sources/Chat/ChatFoot.swift", "Sources/Chat/ChatPick.swift", "Sources/Chat/ChatView.swift",
    "Sources/Chat/Marks/ChatMarks.swift", "docs/chat.md", "scr/that/run.sh"
]

/// Each folder once, those that hold only folders too.
@Test func everyFolderOfTheProjectIsOffered() {
    #expect(
        ChatPick.folders(of: paths) == [
            "Sources/", "Sources/Chat/", "Sources/Chat/Marks/", "docs/", "scr/", "scr/that/"
        ])
    #expect(ChatPick.folders(of: ["a.txt", "nested/"]).isEmpty)   // Git lists a repository in this one so
}

/// The folders are among the first five, but ↩ takes a file, until a "/" says that a folder is meant.
@Test(arguments: [
    ("chat", ["docs/chat.md", "Sources/Chat/ChatFoot.swift", "Sources/Chat/ChatPick.swift", "Sources/Chat/"]),
    ("marks", ["Sources/Chat/Marks/ChatMarks.swift", "Sources/Chat/Marks/"]),
    ("chat/", ["Sources/Chat/"]), ("sources/chat/m", ["Sources/Chat/Marks/", "Sources/Chat/Marks/ChatMarks.swift"]),
    ("docs", ["docs/chat.md", "docs/"]), ("", ["README.md", "Sources/Chat/ChatFoot.swift"])
])
func aFolderIsFoundAsAFileIs(query: String, first: [String]) {
    let all = paths + ChatPick.folders(of: paths)
    let rows = ChatPick.files(all, all.map(ProjectFiles.FuzzyPath.init), query, to: "codex")
    #expect(rows.prefix(first.count).map(\.insert) == first.map { $0 + " " })
    #expect(rows.allSatisfy { ($0.symbol == "folder") == $0.insert.hasSuffix("/ ") })
}

/// It goes to the agent as a path, as a file does.
@Test func aFolderIsNamedByItsPath() {
    let all = ChatPick.folders(of: ["Sources/My Files/a.txt"])
    let rows = ChatPick.files(all, all.map(ProjectFiles.FuzzyPath.init), "files/", to: "claude")
    let folder = ChatPick.Row(
        title: "My Files", note: "Sources", insert: "@\"Sources/My Files/\" ", section: .files, symbol: "folder")
    #expect(rows == [folder])
}

/// The mode after this one, and after the last the first. One that is in no menu, as asking for nothing, goes to the
/// first; with nothing to go to there is none.
@MainActor
@Test(
    arguments: [
        (ChatSetup.Mode.manual, [.manual, .acceptEdits, .plan], ChatSetup.Mode.acceptEdits),
        (.plan, [.manual, .acceptEdits, .plan], .manual), (.bypassPermissions, [.manual, .plan], .manual),
        (.manual, [.manual], nil), (.manual, [], nil)
    ] as [(ChatSetup.Mode, [ChatSetup.Mode], ChatSetup.Mode?)])
func theNextModeIsMarkedInTheMenu(now: ChatSetup.Mode, offered: [ChatSetup.Mode], next: ChatSetup.Mode?) {
    let line = ChatSetupLine(model: ChatModel(id: "a", app: BareApp().app), setup: ChatSetup(mode: now))
    let rows = ChatSetupLine.turning(line.modes(.init(modes: offered)))
    let marked = zip(offered, rows).filter(\.1.isNext).map(\.0)
    #expect(marked == (next.map { [$0] } ?? []))
}

extension OneAtATime {
    /// A list goes on in the next line, a numbered one with its number and a box empty. An item without words ends it.
    @Test(arguments: [
        ("- one", "- one\n- "), ("* one", "* one\n* "), ("9. nine", "9. nine\n10. "),
        ("- [x] done", "- [x] done\n- [ ] "), ("a\n  - in", "a\n  - in\n  - "),
        ("- one\n- ", "- one\n"), ("- [ ] ", ""), ("1. one\n2. ", "1. one\n"),
        ("one", "one\n"), ("-one", "-one\n"), ("a - b", "a - b\n"), ("2026. It was", "2026. It was\n"),
        ("- one\n", "- one\n\n")
    ])
    func aNewLineGoesOnWithItsList(typed: String, then: String) throws {
        for key in [NSEvent.ModifierFlags.shift, .option, .control] {   // ⇧↩, ⌥↩ and ⌃↩
            let (prompt, text) = try field(typed)
            text.keyDown(with: try returnKey(key))
            #expect(text.string == then && prompt.caret == then.utf16.count)
        }
    }

    /// ⌘Z ends where the field was filled anew, as when its words are sent: the steps before are of a text that's gone.
    @Test func undoEndsWhereTheWordsWereSent() throws {
        let (prompt, text) = try field("")
        let undo = try #require(text.undoManager)
        undo.groupsByEvent = false   // no event ends a step here
        func type(_ words: String) {
            undo.beginUndoGrouping()
            text.insertText(words, replacementRange: NSRange(location: 0, length: 0))
            undo.endUndoGrouping()
        }
        type("Send this")
        #expect(undo.canUndo)
        prompt.value = ""
        try #require(!undo.canUndo)   // such a step would end the process: its range is past the end
        type("abc")
        undo.undo()
        #expect(text.string.isEmpty && !undo.canUndo)
    }

    /// With Check Spelling While Typing on, macOS underlines a word and leaves it: "tsx" stays "tsx". What it puts in for
    /// a word of the person's own list, it does as everywhere.
    @Test func noWordIsCorrected() throws {
        let (_, text) = try field("")
        text.isContinuousSpellCheckingEnabled = true
        let checks = NSTextCheckingResult.CheckingType(rawValue: text.enabledTextCheckingTypes)
        #expect(checks.contains(.spelling) && checks.isDisjoint(with: [.correction, .quote, .dash]))
        #expect(checks.contains(.replacement) == NSSpellChecker.isAutomaticTextReplacementEnabled)
        #expect(text.inlinePredictionType == .no)
        if #available(macOS 15, *) { #expect(text.mathExpressionCompletionType == .no) }
    }

    /// A word an input method still composes is in the field like any other: the draft has it, the grey words don't stay
    /// over it, and it isn't lost under a message that is taken back.
    @Test func aWordBeingComposedIsInTheField() throws {
        let (_, model, text) = try chat("claude", nil, offers: []), handle = try #require(handles.last)
        let labels = try #require(text.window?.contentView).allSubviews(of: NSTextField.self)
        let grey = try #require(labels.first { $0.stringValue.hasPrefix("Message ") })
        #expect(!grey.isHidden)
        compose("にほn", in: text)
        #expect(grey.isHidden && model.draft.text == "にほn")
        compose("", in: text)   // given up
        #expect(!grey.isHidden && model.draft.text.isEmpty)
        compose("にほn", in: text)
        handle.putBack(ChatDraft(text: "Before"), model)
        #expect(text.string == "Before\nにほn")
    }

    /// Send takes a word being composed along as it is shown, and leaves nothing of it in the field.
    @Test func sendTakesAWordBeingComposed() async throws {
        let rig = try await AppRig(files: [:]), handle = ChatField.Handle()
        defer { rig.done() }
        rig.app.sessions = [try await rig.client.call(SessionCreate(cwd: rig.repo, command: "/bin/cat"))]
        let model = ChatModel(id: rig.app.sessions[0].id, app: rig.app)
        let window = window(ChatFoot(model: model, field: handle), 500, 300), view = try #require(window.contentView)
        handle.focus()
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("Translate ", replacementRange: NSRange(location: 0, length: 0))
        compose("にほn", in: text)
        view.layoutSubtreeIfNeeded()
        try #require(spoken(in: view).first { $0.spokenWords == "Send" }).spokenPress()
        #expect(try await waitFor(5) { model.sent == ["Translate にほn"] })
        #expect(text.string.isEmpty && !text.hasMarkedText() && model.draft.isEmpty)
        compose("に", in: text)   // the next word is by itself
        #expect(text.string == "に" && model.draft.text == "に")
    }

    /// ⌘↩ amid a word is the input method's first, as ↩ is, and sends once the word is whole: a message went without it.
    @Test func sendingNowWaitsForTheWord() throws {
        let (prompt, text) = try field("Translate "), key = try returnKey(.command)
        var sent: [String] = []
        prompt.onReturnNow = { sent.append(prompt.value) }
        compose("にほn", in: text)
        #expect(!text.performKeyEquivalent(with: key))
        text.keyDown(with: key)
        #expect(sent.isEmpty && text.hasMarkedText())
        text.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))   // it ends the word
        text.keyDown(with: key)   // and lets the key go
        #expect(sent == ["Translate 日本"])
        #expect(text.performKeyEquivalent(with: key) && sent.count == 2)
    }

    /// ↩ and ⌘↩ held down send nothing more, also where the first press only ended a word: the field is empty by then,
    /// and in an empty one they answer.
    @Test(arguments: [NSEvent.ModifierFlags(), .command]) func aHeldReturnSendsNothingMore(mods: NSEvent.ModifierFlags)
        throws
    {
        let (prompt, text) = try field("Translate "), key = try returnKey(mods), held = try returnKey(mods, held: true)
        var sent: [String] = []
        prompt.onReturn = { sent.append($0) }
        prompt.onReturnNow = { sent.append(prompt.value) }
        func press(_ key: NSEvent) { if !text.performKeyEquivalent(with: key) { text.keyDown(with: key) } }
        compose("にほn", in: text)
        press(held)
        text.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))   // the first press ended it
        text.keyDown(with: held)   // and the input method lets the rest go
        press(held)
        #expect(sent.isEmpty)
        press(key)
        press(held)
        #expect(sent == ["Translate 日本"])
    }

    /// A click on the field's grey words, those of the empty one and those after a command, is one in its text.
    @Test(arguments: [("", ""), ("/model", " <name>")])
    func aClickOnTheGreyWordsIsOneInTheText(typed: String, tail: String) throws {
        let (prompt, text) = try field(typed), pane = try #require(prompt.superview)
        (prompt.placeholder, prompt.tail) = ("Message Claude Code", tail)
        pane.layoutSubtreeIfNeeded()
        let grey = try #require(prompt.subviews.first { $0 is NSTextField && !$0.isHidden })
        #expect(prompt.hitTest(pane.convert(NSPoint(x: grey.bounds.midX, y: grey.bounds.midY), from: grey)) === text)
    }

    /// In the middle of an item its rest goes to the new one; before its mark there is no list to go on with.
    @Test(arguments: [(3, "- o\n- ne\n- two"), (2, "- \n- one\n- two"), (0, "\n- one\n- two")])
    func aNewLineInsideAnItemSplitsIt(caret: Int, then: String) throws {
        let (_, text) = try field("- one\n- two")
        text.setSelectedRange(NSRange(location: caret, length: 0))
        text.keyDown(with: try returnKey(.shift))
        #expect(text.string == then)
    }

    /// The list over the field has the project's folders, and ⇥ writes the one chosen.
    @Test func aFolderIsWrittenIntoTheField() async throws {
        let (app, _, text) = try chat("claude", nil, offers: [])
        app.land(FilesEvent(worktree: "w", paths: paths))
        text.insertText("Look at @marks/", replacementRange: NSRange(location: 0, length: 0))
        let list = try #require(handles.last?.list)
        #expect(try await waitFor(5) { list.rows.first?.symbol == "folder" })
        text.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(text.string == "Look at @Sources/Chat/Marks/ ")
    }

    /// A bot is sent the text of what is named, and a folder has none.
    @Test func aBotIsOfferedNoFolder() async throws {
        let (app, _, text) = try chat(Bot(id: "juno", name: "Juno").agent, nil, offers: [])
        app.land(FilesEvent(worktree: "w", paths: paths))
        text.insertText("@marks", replacementRange: NSRange(location: 0, length: 0))
        let list = try #require(handles.last?.list)
        #expect(try await waitFor(5) { list.rows.contains { $0.title == "ChatMarks.swift" } })
        #expect(!list.rows.contains { $0.symbol == "folder" })
    }

    /// ⇧⇥ goes through the modes of the menu, also while the agent works.
    @Test func shiftTabGoesToTheNextMode() async throws {
        let (app, model, _) = try chat("claude", .manual, offers: [.manual, .acceptEdits, .plan])
        app.sessions[0].status = .working
        #expect(await model.nextMode() && model.setup?.mode == .acceptEdits)
        #expect(await model.nextMode() && model.setup?.mode == .plan)   // the first may still be on its way
        #expect(await model.nextMode() && model.setup?.mode == .manual)
        // Not while it asks something: in its terminal the key would answer that.
        app.sessions[0].status = .waiting
        #expect(await !model.nextMode() && model.changing?.to.mode == .manual)
    }

    /// The mode chosen shows until the next letter, also while the keys that send a message have its place.
    @Test func theModeChosenShowsUntilTheNextLetter() async throws {
        let (_, model, text) = try chat("claude", .manual, offers: [.manual, .plan])
        text.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        #expect(try await waitFor(5) { model.showsMode })
        text.insertText("a", replacementRange: NSRange(location: 0, length: 0))
        #expect(!model.showsMode && text.string == "a")
    }

    /// Without modes ⇧⇥ stays the field's own, as it is while a list is open over it.
    @Test func shiftTabIsOnlyForModes() async throws {
        let (_, model, text) = try chat("claude", nil, offers: [.manual, .plan])
        #expect(!model.turnsModes)
        model.show(talk(.manual))
        #expect(model.turnsModes)
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        let list = try #require(handles.last?.list)
        #expect(try await waitFor(5) { list.isOpen })
        text.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        await Task.yield()
        #expect(!model.showsMode && !model.tuning && list.isOpen && text.string == "/")
    }

    /// Letters typed while the chat is being drawn stay in the field. For a fast typist the one typed just then was gone,
    /// and with it all that ⌘Z knew.
    @Test func lettersTypedAsTheChatIsDrawnStay() throws {
        let (_, model, text) = try chat("claude", nil, offers: [])
        for letter in "Then that" {
            withObservationTracking {
                _ = model.draft
            } onChange: {   // as the letter is typed, on its thread
                MainActor.assumeIsolated { text.window?.contentView?.layoutSubtreeIfNeeded() }
            }
            text.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        #expect(text.string == "Then that" && model.draft.text == text.string)
    }

    /// The field grows with its words to half of the pane, then they scroll in it; a lower pane leaves it less.
    @Test func theFieldGrowsToHalfOfThePane() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("claude")]
        model.show(.init(turns: [.init(id: "a", role: .agent, text: "Hi")], more: false, known: true))
        let window = window(ChatView(model: model, watched: Watched(.conversation, in: app), field: handle), 500, 600)
        let view = try #require(window.contentView), prompt = try #require(handle.prompt)
        func height(_ lines: Int) async throws -> CGFloat {
            prompt.value = Array(repeating: "Line", count: lines).joined(separator: "\n")
            view.layoutSubtreeIfNeeded()
            return prompt.frame.height
        }
        let one = try await height(1)
        #expect(try await waitFor { try await height(9) > 8 * one })
        #expect(try await waitFor { try await height(60) == 300 })
        window.setContentSize(NSSize(width: 500, height: 400))
        #expect(try await waitFor { try await height(60) == 200 })
    }

    /// Page Up and Page Down go through the conversation while the field has the keys, with words in it or without;
    /// Home and End, or ⌥ with the other two, to its start and its end. What the agent says moves only a page that is at
    /// its end.
    @Test(arguments: ["", "Half a message"]) func theFieldsKeysScrollTheConversation(typed: String) async throws {
        Motion.pinned = true   // Home slides, as going to any message does
        defer { Motion.pinned = nil }
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("claude")]
        func say(_ count: Int) {
            let said = (0..<count).map { ChatModel.Turn(id: "\($0)", role: .agent, text: "Line \($0)") }
            model.show(.init(turns: said, more: false, known: true))
        }
        say(1)
        model.draft.text = typed
        let window = window(ChatView(model: model, watched: Watched(.conversation, in: app), field: handle), 500, 400)
        let view = try #require(window.contentView)
        handle.focus()
        let text = try #require(window.firstResponder as? NSTextView)
        /// What the page shows, and how much there is under it.
        func page(laidOut: Bool = true) throws -> (seen: NSRect, below: CGFloat) {
            if laidOut { view.layoutSubtreeIfNeeded() }
            let page = try #require(view.allSubviews(of: NSScrollView.self).max { $0.frame.height < $1.frame.height })
            let seen = page.documentVisibleRect
            return (seen, (page.documentView?.frame.height ?? 0) - seen.maxY)
        }
        func press(_ key: Selector) { text.doCommand(by: key) }
        /// Says more and waits until it is there, under what the page shows or at its foot.
        func hears(_ count: Int, stays: Bool, _ line: Int = #line) async throws {
            let before = try page()
            say(count)
            let isThere = try await waitFor(5) {
                let now = try page()
                return now.seen.minY + now.below > before.seen.minY + before.below + 10
                    && abs(stays ? now.seen.minY - before.seen.minY : now.below) < 2
            }
            let now = try page()
            #expect(isThere, "line \(line): \(before), \(now)")
        }

        press(#selector(NSResponder.scrollPageUp(_:)))   // with nothing to go through, the page still follows
        try await hears(60, stays: false)
        let height = try page().seen.height
        press(#selector(NSResponder.scrollPageUp(_:)))
        let step = try page().below
        #expect(step > height / 2 && step < height)   // some lines of the page before stay in sight
        #expect(step == step.rounded())   // text between two pixels would be blurred
        press(#selector(NSResponder.scrollPageUp(_:)))
        #expect(abs(try page().below - 2 * step) < 2)
        try await hears(63, stays: true)
        #expect(!model.endInSight)   // so ↩ starts none of the new tasks that stand there
        let top = try page().seen.minY
        press(#selector(NSResponder.scrollPageDown(_:)))
        #expect(abs(try page().seen.minY - top - step) < 2)
        for (start, end) in [
            (#selector(NSResponder.scrollToBeginningOfDocument(_:)), #selector(NSResponder.scrollToEndOfDocument(_:))),
            (#selector(NSResponder.pageUp(_:)), #selector(NSResponder.pageDown(_:)))
        ] {
            press(start)
            #expect(try await waitFor(5) { try page().seen.minY <= Metrics.pageTop + 1 })
            press(end)
            #expect(try await waitFor(5) { abs(try page().below) < 2 })
        }
        press(#selector(NSResponder.scrollPageUp(_:)))
        press(#selector(NSResponder.scrollToEndOfDocument(_:)))
        #expect(abs(try page(laidOut: false).below) < 2)   // at once, without a new layout
        model.holds = true   // a step was opened in sight of the end
        press(#selector(NSResponder.scrollToEndOfDocument(_:)))
        try await hears(66, stays: false)
        #expect(model.endInSight)
        // Page Up goes up in the very moment more is said, too.
        let end = try page().seen.minY
        press(#selector(NSResponder.scrollPageUp(_:)))
        say(70)
        #expect(try await waitFor(5) { try page().below > step + 20 })
        #expect(abs(end - (try page().seen.minY) - step) < 2)
        #expect(text.string == typed && window.firstResponder === text)
    }

    /// What Crush kept for its next step is in the field again once it is stopped, and no longer shown as sent. Words
    /// that stop it, as it waits for the user of a program, take that along ahead of them.
    @Test(arguments: [true, false]) func whatCrushKeptForLaterIsNotLost(isStopped: Bool) async throws {
        let rig = try await AppRig(files: [:]),
            agent = FieldAgent(stops: ["\u{1B}", "\u{1B}"], givesBack: false, queue: .dropped)
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("agents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(
            AgentManifest(
                id: "crush", name: "Crush", command: "/bin/bash", args: agent.args, env: agent.env,
                stopKeys: ["\u{1B}", "\u{1B}"])
        ).write(to: folder.appendingPathComponent("crush.json"))
        rig.app.sessions = [try await rig.client.call(SessionCreate(cwd: rig.repo, agent: "crush"))]
        let model = ChatModel(id: rig.app.sessions[0].id, app: rig.app)
        #expect(await model.send("Fix the queue"))
        #expect(try await waitFor(20) { model.working })
        let kept = ["Its name", "And its links"]
        for text in kept { #expect(await model.send(text, now: true)) }
        #expect(try await waitFor { agent.lines == ["Fix the queue"] + kept })
        #expect(model.sent == agent.lines)
        if isStopped {
            #expect(await model.stop() == ChatDraft(text: kept.joined(separator: "\n")))
            #expect(model.sent == ["Fix the queue"])
        } else {
            (rig.app.sessions[0].status, rig.app.sessions[0].summary) = (.waiting, "make")
            #expect(await model.send("Go on"))
            #expect(try await waitFor { agent.lines == ["Fix the queue"] + kept + kept + ["Go on"] })
        }
    }

    // MARK: -

    private func field(_ typed: String) throws -> (StartPrompt, NSTextView) {
        let prompt = StartPrompt(placeholder: "", accessibilityLabel: "Message")
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = prompt
        windows.append(window)
        prompt.value = typed
        prompt.focus()
        return (prompt, try #require(window.firstResponder as? NSTextView))
    }

    /// Shows `word` in the text as an input method does while it is composed.
    private func compose(_ word: String, in text: NSTextView) {
        text.setMarkedText(
            word, selectedRange: NSRange(location: word.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func returnKey(_ mods: NSEvent.ModifierFlags, held: Bool = false) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: held, keyCode: 36))
    }

    private func session(_ agent: String) -> Session {
        Session(id: "a", worktreeId: "w", cwd: "/p", command: agent, agent: agent, status: .idle)
    }

    /// A chat in `mode` whose agent offers `offers`, and the text of its field.
    private func chat(
        _ agent: String, _ mode: ChatSetup.Mode?, offers: [ChatSetup.Mode]
    ) throws -> (AppModel, ChatModel, NSTextView) {
        let app = BareApp().app, handle = ChatField.Handle()
        app.sessions = [session(agent)]
        app.part { ChatOffers() }.byPlace[[agent, "/p", ""]] = .init(
            modes: offers, commands: [.init(name: "context", about: "About")])
        let model = ChatModel(id: "a", app: app)
        model.show(talk(mode))
        let window = window(ChatFoot(model: model, field: handle), 500, 300)
        handles.append(handle)
        handle.focus()
        return (app, model, try #require(window.firstResponder as? NSTextView))
    }

    private func talk(_ mode: ChatSetup.Mode?) -> SessionConversation.Conversation {
        .init(turns: [], more: false, known: true, setup: ChatSetup(model: "claude-opus-5-6", mode: mode))
    }

    private func window(_ root: some View, _ width: CGFloat, _ height: CGFloat) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: root)
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        windows.append(window)
        return window
    }
}

/// Kept while the tests run: a view holds its window weakly, and nothing else holds a field's handle.
@MainActor private var windows: [NSWindow] = []
@MainActor private var handles: [ChatField.Handle] = []
