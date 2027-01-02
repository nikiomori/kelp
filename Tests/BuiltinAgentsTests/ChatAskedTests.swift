import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The change an agent asks to make, on the chat's card.

private typealias Step = SessionConversation.Step
private let edit = Step(tool: "Edit", detail: "/p/a.swift", id: "e", waits: true)
private let patch = Step(tool: "apply_patch", detail: "a.swift, b.swift", id: "c", waits: true)

/// The question is matched with the call it is about: by the files it names, or as the only call that waits.
@Test(
    arguments: [
        ("Allow editing a.swift?", [edit], "e"), ("Allow editing /p/a.swift?", [edit], "e"),
        ("Allow editing b.swift?", [edit], nil),
        ("Allow writing b.swift?", [edit, Step(tool: "Write", detail: "b.swift", id: "w", waits: true)], "w"),
        ("Allow editing a.swift?", [Step(tool: "Edit", detail: "/p/a.swift", id: "e")], nil),   // it is done
        ("Allow apply_patch?", [patch], "c"), ("Allow deleting b.swift, editing a.swift?", [edit, patch], "c"),
        ("Allow editing a.swift, /p/b.swift?", [patch], "c"), ("Allow editing a.swift, b.s…?", [patch], "c"),
        ("Allow editing a.swift?", [patch], nil), ("Allow deleting b.swift?", [edit], nil),
        ("Allow Create?", [Step(tool: "Write", detail: "b.swift", id: "w", waits: true)], "w"),
        ("Allow Edit to a.swift?", [edit], "e"),   // Grok's words
        ("Needs your permission", [edit], "e"),
        ("Needs your permission", [edit, Step(tool: "Bash", detail: "make", id: "b", waits: true)], nil),
        ("Allow make?", [edit], nil), ("Allow make?", [Step(tool: "Bash", detail: "make", id: "b", waits: true)], nil)
    ] as [(String, [Step], String?)])
private func aQuestionIsAboutTheCallThatWaits(question: String, steps: [Step], id: String?) {
    let step = AskedChange.step(asked: question, in: steps) { $0.hasPrefix("/") ? $0 : "/p/" + $0 }
    #expect(step?.id == id)
}

/// A permission says what kind it is over what it names. A question of the agent's own that begins like one stays as it
/// is asked, and whole.
@Test(
    arguments: [
        ("Allow touch notes.txt?", nil, nil, nil, ["Allow this command?", "touch notes.txt"]),
        ("Allow guests to edit?", nil, ["All of them", ""], nil, ["Allow guests to edit?"]),
        ("Allow npm test …?", "npm test\nls", nil, nil, ["Allow this command?"]),
        ("Allow editing a.swift, b.s…?", "Update a.swift\nUpdate b.swift", nil, nil, ["Allow editing?"]),
        (
            "Allow guests to edit, …", nil, nil, "Allow guests to edit, or to read?",
            ["Allow guests to edit, or to read?"]
        )
    ] as [(String, String?, [String]?, String?, [String])])
@MainActor private func onlyAPermissionIsTakenApart(
    summary: String, whole: String?, notes: [String]?, own: String?, says: [String]
) {
    var s = Session(id: "a", worktreeId: "w", cwd: "/p", command: "codex", agent: "codex", status: .waiting)
    (s.summary, s.asksWhole, s.choiceNotes, s.choices) = (summary, whole, notes, ["Yes", "No"])
    s.questions = own.map { [SessionQuestion(question: $0, options: [.init(label: "Yes"), .init(label: "No")])] }
    let card = AskCard(model: ChatModel(id: "a", app: BareApp().app), session: s, kind: .choices(["Yes", "No"]))
    #expect([card.asks.title, card.asks.detail].compactMap(\.self) == says)
}

/// The lines of an edit are read as it waits, before it is asked about, so its card comes with them. The one on the
/// card goes first.
@Test(
    arguments: [
        (.working, "", [edit], "e"), (.waiting, "Allow editing /p/a.swift?", [edit], "e"),
        (.waiting, "Allow make?", [Step(tool: "Bash", detail: "make", id: "b", waits: true), edit], "e"),
        (
            .waiting, "Allow writing b.swift?",
            [edit, Step(tool: "Write", detail: "b.swift", id: "w", waits: true)], "w"
        ),
        (.working, "", [Step(tool: "Edit", detail: "/p/a.swift", id: "e")], nil),
        (.working, "", [Step(tool: "Bash", detail: "make", id: "b", waits: true)], nil)
    ] as [(AgentStatus, String, [Step], String?)])
@MainActor private func aChangeIsReadBeforeItIsAskedAbout(
    status: AgentStatus, summary: String, steps: [Step], read: String?
) {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    var s = Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: status)
    s.summary = summary
    app.sessions = [s]
    model.show(.init(turns: [.init(id: "2", role: .did, text: "", steps: steps)], more: false, known: true))
    #expect(model.awaited?.id == read)
}

@Test func theCallsLinesKeepTheirPlaces() {
    let lines = AskedChange.lines([" one", "-two", "+2", "...", "+end"])
    #expect(lines.map(\.text) == ["  one", "- two", "+ 2", "+ end"])
    #expect(lines.map(\.skips) == [false, false, false, true])
    let change = AskedChange(step: "e", path: "a.swift", lines: lines)
    #expect(change.added == 2 && change.removed == 1)
}

/// The words before a question the agent goes on from end nothing: the chat doesn't say when its turn was over. A
/// question at the end of an answer comes after it.
@Test(
    arguments: [
        (.waiting, "Which limit?", ["Three", "Five"], nil, false), (.waiting, "Which limit?", nil, "Limit", false),
        (.waiting, "Allow make?", nil, nil, false), (.waiting, "Which limit do you want?", nil, nil, true),
        (.working, "", nil, nil, false), (.done, "Which limit?", nil, nil, true)
    ] as [(AgentStatus, String, [String]?, String?, Bool)])
@MainActor private func aTurnIsntOverWhileItsQuestionWaits(
    status: AgentStatus, summary: String, choices: [String]?, form: String?, over: Bool
) {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    var session = Session(id: "a", worktreeId: "w", cwd: "/p", command: "codex", agent: "codex", status: status)
    (session.summary, session.choices) = (summary, choices)
    session.questions = form.map { [SessionQuestion(question: $0, options: [])] }
    app.sessions = [session]
    var said = ChatModel.Turn(id: "1", role: .agent, text: "Two questions first.")
    said.ended = Date()
    model.show(.init(turns: [said], more: false, known: true))
    #expect((model.answers["1"] != nil) == over)
}

@MainActor private func asking(_ lines: Int) -> ChatModel {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    var s = Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .waiting)
    s.summary = "Allow editing a.swift?"
    app.sessions = [s]
    var did = ChatModel.Turn(id: "2", role: .did, text: "Edited a.swift", steps: [edit])
    did.asking = "Wants to edit a.swift"
    let said = String(repeating: "Words before it.\n\n", count: 12)
    model.show(.init(turns: [.init(id: "1", role: .agent, text: said), did], more: false, known: true))
    model.change = AskedChange(step: "e", path: "a.swift", lines: AskedChange.lines((0..<lines).map { "+\($0)" }))
    return model
}

extension OneAtATime {
    /// The run says what the agent wants while it asks, and what it did once it is answered; the lines go with the
    /// question.
    @Test func anEditThatWaitsIsNotSaidToBeDone() throws {
        let model = asking(3), turn = try #require(model.turns.last)
        #expect(model.line(of: turn) == "Wants to edit a.swift" && model.asking?.lines.count == 3)
        model.app.sessions[0].status = .working
        #expect(model.line(of: turn) == "Edited a.swift" && model.asking == nil)
    }

    /// A command isn't said to have run while it still does.
    @Test(arguments: [([], "1 commands"), ([ChatDeed(.ran, 2)], "Ran 2 commands")] as [([ChatDeed], String)])
    func aCommandThatRunsHasNotRun(before: [ChatDeed], says: String) {
        let app = BareApp().app, ran = [ChatDeed(.ran, 1 + before.reduce(0) { $0 + $1.count })]
        app.sessions = [
            Session(id: "a", worktreeId: "w", cwd: "/p", command: "codex", agent: "codex", status: .working)
        ]
        let step = SessionConversation.Step(tool: "shell", detail: "sleep 9", id: "e", waits: true)
        var did = ChatModel.Turn(id: "1", role: .did, text: "", steps: [step])
        (did.deeds, did.askingDeeds) = (ran, before + [ChatDeed(.wantsRun, 1)])
        let model = ChatModel(id: "a", app: app)
        model.show(.init(turns: [did], more: false, known: true))
        #expect(model.line(of: did) == says)
        app.sessions[0].status = .done
        #expect(model.line(of: did) == ChatDeed.line(ran))
    }

    /// The first of two edits was allowed, which is noted after the run. That asks for the second one still.
    @Test func whatWasAllowedBeforeDoesntHideTheChange() throws {
        let model = asking(3), turn = try #require(model.turns.last)
        var noted = ChatModel.Turn(id: "3", role: .did, text: "Allowed editing a.swift")
        noted.note = ChatNotice(.allowed, "Allow editing a.swift?")
        model.show(.init(turns: model.turns + [noted], more: false, known: true))
        #expect(model.asking?.lines.count == 3 && model.line(of: turn) == "Wants to edit a.swift")
    }

    /// A long change shows its first lines; all of them take half the chat at most, so the buttons stay in sight.
    @Test func aLongChangeLeavesRoomForItsButtons() throws {
        let model = asking(200)
        model.height = 600
        func height() throws -> CGFloat {
            NSHostingView(rootView: AskedLines(model: model, change: try #require(model.change)).frame(width: 400))
                .fittingSize.height
        }
        let few = try height()
        #expect(few > 100 && few < 250)
        model.change?.whole = true
        #expect(try height() > 300 && height() < 360)
        model.change = AskedChange(step: "e", path: "a.swift", lines: AskedChange.lines(["+1"]))
        #expect(try height() < 80)
    }

    /// The chat of `model` in a window that isn't shown.
    private func window(_ model: ChatModel, _ width: CGFloat, _ height: CGFloat) -> NSWindow {
        let view = ChatHost(
            rootView: ChatView(
                model: model, watched: Watched(.conversation, in: model.app), field: ChatField.Handle()))
        view.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .titled, backing: .buffered,
            defer: false)
        window.contentView = view
        return window
    }

    /// In one of four panes too the lines give way, so the buttons stand in sight right over the field, whatever
    /// fraction of a point a part of its height is. At 280 even the fewest lines are too many, so the card scrolls.
    @Test(arguments: [280, 300, 340, 341, 345, 400] as [CGFloat])
    func aLowPaneShowsTheButtonsUnderAChange(height: CGFloat) async throws {
        let model = asking(0), long = String(repeating: " word", count: 14)   // two lines each
        model.app.sessions[0].allowsForSession = "every edit"
        let turns = model.turns, setup = ChatSetup(model: "claude-opus-5-6", effort: "xhigh", mode: .acceptEdits)
        model.show(.init(turns: turns, more: false, known: true, setup: setup))
        model.change = AskedChange(
            step: "e", path: "a.swift", lines: AskedChange.lines((0..<200).map { "+\($0)" + long }))
        let window = window(model, 420, height), view = try #require(window.contentView)
        #expect(
            try await waitFor(5) {
                view.layoutSubtreeIfNeeded()
                guard let field = view.allSubviews(of: NSTextView.self).first(where: \.isEditable) else { return false }
                let top = window.convertToScreen(field.convert(field.bounds, to: nil)).maxY
                let buttons = spoken(in: view).filter {
                    ["Deny", "This Session", "Allow"].contains($0.spokenWords)
                }
                return buttons.count == 3 && buttons.allSatisfy { (0...20).contains($0.spokenFrame.minY - top) }
            })
        let scrolls = view.allSubviews(of: NSScrollView.self)   // the outermost ones: the card's has the lines' in it
        #expect(height == 280 || scrolls.allSatisfy { $0.allSubviews(of: NSScrollView.self).isEmpty })
    }

    /// The card takes the conversation's room, and the conversation stays at its end.
    @Test func theConversationStaysAtItsEndWhenTheAgentAsks() async throws {
        let model = asking(8)
        model.app.sessions[0].status = .working
        let window = window(model, 500, 600), view = try #require(window.contentView)
        func scroll() -> NSScrollView? {
            view.layoutSubtreeIfNeeded()
            return view.allSubviews(of: NSScrollView.self).max { $0.frame.height < $1.frame.height }
        }
        func left() -> CGFloat {
            scroll().map { ($0.documentView?.frame.height ?? 0) - $0.documentVisibleRect.maxY } ?? .infinity
        }
        #expect(try await waitFor(5) { abs(left()) < 1 })
        let before = try #require(scroll()).frame.height
        model.app.sessions[0].status = .waiting
        #expect(try await waitFor(5) { (scroll()?.frame.height ?? before) < before - 100 && abs(left()) < 1 })
    }
}

/// The field says what words do there: a plan is changed by them, whether its answers are Kelp's or the agent's own. A
/// dialog that the user opened is up between two turns, or after one that was stopped amid a call: words are a message.
@Test(
    arguments: [
        (PlanAsk.question, ["Approve", "Quit plan"], true, nil, "Or say what to change"),
        (PlanAsk.question, nil, true, nil, "Or say what to change"),
        ("Allow ls?", nil, true, nil, "Or tell it what to do instead"),
        ("Which limit?", ["Three", "Five"], true, nil, "Or type another answer"),
        ("Grok asks: ls", nil, true, nil, "Message Grok"),   // only its terminal takes an answer
        ("Which of these?", nil, true, nil, "Or type another answer"),   // boxes to tick, in its terminal
        ("What is it called?", [], true, nil, "Your answer"),   // only words answer it
        ("What is it called?", [], false, nil, "Your answer"),
        ("/config", nil, false, nil, "Message Grok"), ("/config", nil, true, false, "Message Grok")
    ] as [(String, [String]?, Bool, Bool?, String)])
@MainActor private func theFieldSaysWhatWordsDo(
    summary: String, choices: [String]?, calls: Bool, over: Bool?, says: String
) {
    let app = BareApp().app
    var s = Session(id: "a", worktreeId: "w", cwd: "/p", command: "grok", agent: "grok", status: .waiting)
    (s.summary, s.choices, s.questionId) = (summary, choices, summary.hasPrefix("Grok asks") ? "" : "q")
    app.sessions = [s]
    var turn = ChatModel.Turn(id: "t", role: .agent, text: "I have read it.")
    (turn.steps, turn.over) = ([Step(tool: "Ask", detail: "", id: "e", waits: calls ? true : nil)], over)
    let model = ChatModel(id: "a", app: app)
    model.show(.init(turns: [turn], more: false, known: true))
    #expect(model.fieldSays == says)
}

/// What an agent asks before it does what a command says ("/delete") stands under the conversation, and words are a
/// message that waits for the answer. No answer is marked, so ↩ alone takes none. What runs in the turn beneath doesn't
/// wait for it. The terminal shows only when nothing else has the answers.
@Test(arguments: [["Delete", "Cancel"], nil] as [[String]?])
@MainActor private func whatACommandMakesAnAgentAskKeepsTheConversation(choices: [String]?) async {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    var s = Session(id: "a", worktreeId: "w", cwd: "/p", command: "grok", agent: "grok", status: .waiting)
    (s.summary, s.choices, s.choiceAt) = ("Delete this session permanently?", choices, choices.map { _ in -1 })
    app.sessions = [s]
    var runs = ChatModel.Turn(id: "t", role: .did, text: "Ran 1 command")
    runs.asking = "Wants to run 1 command"
    model.show(.init(turns: [runs], more: false, known: true, asksFirst: true))
    #expect(model.line(of: runs) == "Ran 1 command")
    #expect(!model.asksFirst && model.waitsToStart && model.fieldSays == "Message Grok")
    #expect(model.asks == choices.map { .choices($0) } ?? .look && model.chosen == nil)
    #expect(model.move(1) == (choices != nil) && model.chosen == choices.map { _ in 0 })
    var shown = false
    model.showTerminal = { _ in shown = true }
    await model.followCommand("/delete", after: "t", wait: .seconds(0.05))
    #expect(shown == (choices == nil))
}
