import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// A finished turn's work as one line, a turn an error ended, and what is typed while the agent works.

private typealias Turn = SessionConversation.Turn
private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }
private func ask(_ id: String, _ second: Double, amid: Bool? = nil) -> Turn {
    var turn = Turn(id: id, role: .user, text: id, at: at(second))
    turn.amid = amid
    return turn
}
private func did(
    _ id: String, _ steps: [(String, String, Bool)] = [("Bash", "ls", false)],
    files: [SessionTurn.Turn.File] = []
) -> Turn {
    .init(
        id: id, role: .did, text: id,
        steps: steps.map { .init(tool: $0.0, detail: $0.1, failed: $0.2 ? true : nil) }, files: files)
}
private func say(_ id: String, _ second: Double, over: Bool? = nil) -> Turn {
    var turn = Turn(id: id, role: .agent, text: id)
    turn.ended = at(second)
    turn.over = over
    return turn
}

@Test(
    arguments: [
        ([ask("q", 0), did("d"), say("w", 5), did("e"), say("a", 9)], false, ["q", "work a", "a"]),
        ([ask("q", 0), did("d"), say("a", 9)], true, ["q", "work d", "a"]),   // still at it: its words stay
        ([ask("q", 0), did("d")], false, ["q", "work d"]),   // stopped before it answered
        ([ask("q", 0), say("a", 9)], false, ["q", "a"]),   // nothing to fold
        ([did("d"), say("a", 9)], false, ["d", "a"]),   // its prompt isn't read yet
        ([ask("q", 0), did("d"), say("a", 9), ask("r", 10), did("e")], true, ["q", "work a", "a", "r", "work e"]),
        // The turn is over and its answer given, though something of it goes on in the background.
        ([ask("q", 0), did("d"), say("a", 9, over: true)], true, ["q", "work a", "a"]),
        // Woken by that, the agent answers again: each answer keeps its own work.
        (
            [ask("q", 0), did("d"), say("a", 9, over: true), did("e"), say("b", 20, over: true)], true,
            ["q", "work a", "a", "work b", "b"]
        ),
        ([ask("q", 0), did("d"), say("a", 9, over: true), did("e")], true, ["q", "work a", "a", "e"]),
        // It was stopped in its words, and the agents it had sent woke it. Words an error cut short are no answer.
        (
            [ask("q", 0), did("d"), say("a", 9, over: false), did("e"), say("w", 15), did("f"), say("b", 20)], false,
            ["q", "work a", "a", "work b", "b"]
        ),
        ([ask("q", 0), did("d"), say("a", 9, over: false), say("b", 20, over: true)], true, ["q", "work a", "a", "b"]),
        ([ask("q", 0), did("d"), say("a", 9, over: false)], true, ["q", "work d", "a"]),
        // Stopped, and told something else: its words stay in their own turn.
        (
            [ask("q", 0), did("d"), say("a", 9, over: false), ask("r", 10), did("e"), say("b", 20)], false,
            ["q", "work a", "a", "r", "work b", "b"]
        ),
        // What the user sent amid the work stays in sight, and the work on both its sides folds.
        (
            [ask("q", 0), did("d"), ask("m", 4, amid: true), did("e"), say("a", 9)], false,
            ["q", "work m", "m", "work a", "a"]
        ),
        ([ask("q", 0), did("d"), ask("m", 4, amid: true), did("e")], true, ["q", "work d", "m", "work e"])
    ] as [([SessionConversation.Turn], Bool, [String])])
func theWorkBeforeAnAnswerFolds(turns: [SessionConversation.Turn], working: Bool, shown: [String]) {
    #expect(ChatItem.all(turns, ChatAnswer.all(turns, working: working)).map(\.id) == shown)
}

/// The work around a message sent amid it, and the work after an answer, each took its own time; the answer took all.
@Test func eachPieceOfWorkTookItsOwnTime() {
    var after = did("e")
    after.at = at(100)
    let turns = [
        ask("q", 0), did("d"), ask("m", 40, amid: true), did("f"), say("a", 90, over: true), after, say("b", 130)
    ]
    let answers = ChatAnswer.all(turns, working: false)
    let took = ChatItem.all(turns, answers).compactMap { if case .fold(let fold) = $0 { fold.seconds } else { nil } }
    #expect(took == [40, 50, 30])
    #expect(answers["a"]?.began == at(0) && answers["b"]?.began == nil)
    // Only after the last answer to a prompt can another chat go on, or the turn be undone: all of it.
    #expect(answers["a"]?.goesOn == true && answers["b"]?.goesOn == false)
    #expect(answers["b"]?.holds(at(0)) == true)
    #expect(ChatAnswer.all(Array(turns.prefix(5)), working: true)["a"]?.goesOn == false)
    #expect(ChatAnswer.all(Array(turns.prefix(6)), working: true)["a"]?.goesOn == true)
}

@Test func aFoldSaysWhatItTookAndMade() throws {
    let turns = [
        ask("q", 0),
        did(
            "d", [("Read", "/a", false), ("Read", "/a", false), ("Read", "/b", false), ("Bash", "make", true)],
            files: [.init(path: "/a", added: 2, removed: 1)]),
        did(
            "e", [("Bash", "make", false)],
            files: [.init(path: "/a", added: 1, removed: 0), .init(path: "/c", added: 1, removed: 0)]),
        say("a", 134)
    ]
    let answers = ChatAnswer.all(turns, working: false)
    guard case .fold(let fold)? = ChatItem.all(turns, answers).dropFirst().first else {
        Issue.record("nothing folded")
        return
    }
    #expect(fold.words == "2 files read, 2 commands" && fold.failed == 1 && fold.seconds == 134)
    #expect(fold.made.files == [.init(path: "/a", added: 3, removed: 1), .init(path: "/c", added: 1, removed: 0)])
    let answer = try #require(answers["a"])
    #expect(answer.words.count == 2 && answer.timed(false).words.count == 1)   // said once
}

/// What the user said no to, and what its agent then left out, didn't go wrong.
@Test func aFoldCountsWhatFailedWithoutWhatNeverRan() throws {
    var run = did("d", [("Bash", "a", true), ("Bash", "b", true), ("Bash", "c", true)])
    run.steps?[0].notRun = .denied
    run.steps?[1].notRun = .skipped
    let fold = ChatFold(work: [run], began: nil, ended: nil, before: "a")
    #expect(fold.words == "3 commands" && fold.failed == 1)
}

@Test(arguments: [
    ("Please run /login · API Error: 401", true), ("OAuth token has expired", true),
    ("API Error: Connection lost mid-response.", false)
])
func aLostSignInIsTold(reason: String, login: Bool) { #expect(ChatStopped.wantsLogin(reason) == login) }

extension OneAtATime {
    /// Find opens the work its match is in.
    @Test func findOpensAFold() async {
        let model = chat(.done)
        model.show(
            .init(turns: [ask("q", 0), did("d"), say("needle", 5), did("e"), say("a", 9)], more: false, known: true))
        await model.search("needle")
        #expect(model.unfolded == ["work a"])
    }

    /// The error that ended a turn is said once, over its button. A plan limit's strip says that one.
    @Test func anErrorIsSaidOnce() {
        let model = chat(.error)
        model.app.sessions[0].summary = "API Error: Overloaded"
        var turns = [ask("q", 0), say("Half an answer.\n\nAPI Error: Overloaded", 5)]
        model.show(.init(turns: turns, more: false, known: true))
        #expect(model.stopped.map { model.turns(without: $0).map(\.text) } == ["q", "Half an answer."])
        #expect(model.answers.isEmpty)   // cut short, so nothing folds
        turns[1].text = "API Error: Overloaded"
        model.show(.init(turns: turns, more: false, known: true))
        #expect(model.turns(without: "API Error: Overloaded").map(\.text) == ["q"])
        // What the chat's file says of it goes before what the agent reports, which may be nothing.
        model.app.sessions[0].summary = ""
        var failed = did("f", [])
        failed.note = ChatNotice(.requestFailed, "429 Too Many Requests")
        model.show(.init(turns: turns + [failed], more: false, known: true))
        #expect(model.stopped == "429 Too Many Requests")
        #expect(model.turns(without: "429 Too Many Requests").map(\.text) == turns.map(\.text))
        model.app.sessions[0].limitHit = .init(kind: "5-hour", resets: nil)
        #expect(model.stopped == nil)
        model.app.sessions[0].limitHit = nil
        model.app.sessions[0].status = .working
        #expect(model.stopped == nil)
    }

    /// ⌘↩ in the field is its own key; with other modifiers it stays the window's.
    @Test(arguments: [
        (UInt(0), 1), (NSEvent.ModifierFlags.shift.rawValue, 0), (NSEvent.ModifierFlags.option.rawValue, 0)
    ])
    func commandReturnSendsNow(more: UInt, sent: Int) throws {
        let prompt = StartPrompt(placeholder: "", accessibilityLabel: "Message")
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 200, height: 80), styleMask: .titled, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = prompt
        prompt.focus()
        var count = 0
        prompt.onReturnNow = { count += 1 }
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .init(rawValue: more)], timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        _ = prompt.performKeyEquivalent(with: key)
        #expect(count == sent)
    }

    private func chat(_ status: AgentStatus) -> ChatModel {
        let app = BareApp().app
        app.sessions = [
            Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: status)
        ]
        return ChatModel(id: "a", app: app)
    }
}

/// Text over 32 KB goes with the message as a file, whole; shorter text, and a copied file, are pasted as ever.
@Test @MainActor func aLongPasteBecomesAFile() throws {
    let pb = NSPasteboard(name: .init(UUID().uuidString))
    defer { pb.releaseGlobally() }
    func paste(_ text: String) -> String? {
        pb.clearContents()
        pb.setString(text, forType: .string)
        return HostDrop.savedText(pb)
    }
    #expect(paste(String(repeating: "a", count: 32 << 10)) == nil)
    let long = String(repeating: "я", count: 17 << 10), path = try #require(paste(long))
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(path.hasSuffix(".txt"))
    #expect(try String(contentsOfFile: path, encoding: .utf8) == long)
}
