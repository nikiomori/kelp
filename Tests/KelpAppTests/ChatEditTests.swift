import AppKit
import Core
import Foundation
import Testing

@testable import BuiltinAgents
@testable import KelpKit

private typealias Turn = SessionConversation.Turn

/// "u" a message, "a" an answer that ended, "d" a run of tools, "/" a command and "p" what it printed.
private func turns(_ kinds: String) -> [Turn] {
    kinds.enumerated().map { index, kind in
        let at = Date(timeIntervalSince1970: Double(index) * 10), id = "\(kind)\(index)"
        switch kind {
        case "u": return Turn(id: id, role: .user, text: "Ask \(index)", at: at)
        case "#": return Turn(id: id, role: .user, text: "[Image #1] what is it?", at: at)
        case "/": return Turn(id: id, role: .user, text: "/context", at: at)
        case "d": return Turn(id: id, role: .did, text: "Read a file", at: at)
        case "p":
            var printed = Turn(id: id, role: .agent, text: "12%", at: at)
            printed.printed = .plain
            return printed
        default:
            var said = Turn(id: id, role: .agent, text: "Said \(index)", at: at)
            said.ended = at
            return said
        }
    }
}

/// Which messages show Edit, and where the new chat starts for each.
@Test(arguments: [
    ("ua", false, ["u0": "start"]),
    ("uauda", false, ["u0": "start", "u2": "a1"]),
    ("ua", true, [:]),   // the start isn't read yet
    ("uaudu", false, ["u0": "start", "u2": "a1"]),   // typed while it worked
    ("uudau", false, ["u0": "start", "u4": "a3"]),
    ("ua/pu", false, ["u0": "start", "u4": "a1"]),   // a command in between is nothing it was asked
    ("ua#au", false, ["u0": "start", "u4": "a3"]),   // the picture can't be sent again
    ("/pua", false, ["u2": "start"])
])
func theMessagesThatCanBeAskedAnotherWay(kinds: String, more: Bool, places: [String: String]) {
    let turns = turns(kinds), answers = ChatAnswer.all(turns, working: false)
    let found = ChatEdit.places(turns, answers, more: more).mapValues { place in
        guard case .after(let answer) = place else { return "start" }
        return answers.first { $0.value == answer }?.key ?? "?"
    }
    #expect(found == places)
}

/// The room for a message's Edit is there while the answer is written, so its words don't move when the file has them.
@Test(arguments: [("u", true), ("ud", true), ("uda", false), ("ua", true), ("uau", true), ("udu", false)])
func aMessageKeepsItsRoomUntilTheWorkFolds(kinds: String, last: Bool) throws {
    let turns = turns(kinds), answers = ChatAnswer.all(turns, working: false), items = ChatItem.all(turns, answers)
    let index = try #require(items.lastIndex { $0.id.hasPrefix("u") })
    #expect(ChatItem.hasRoom(items, index, ChatEdit.places(turns, answers, more: false)) == last)
}

/// So is it under one that was sent and isn't in the file yet, or it would move once it is.
@MainActor @Test func aSentMessageCanBeEditedAsItWillBe() {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app), sent = [Turn(id: "sent 0", role: .user, text: "Go on")]
    #expect(model.canAskAside && model.editable([:], sent: sent)["sent 0"] == .start)
    #expect(model.editable([:], sent: [Turn(id: "sent 0", role: .user, text: "/context")]).isEmpty)
}

/// The message is changed in its own place: what is typed under the conversation stays there, and is what a restart
/// brings back.
@MainActor @Test func editingAMessageLeavesWhatIsTypedAlone() async throws {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app)
    model.draft = ChatDraft(text: "half a thought")
    let comments = CommentSend.heading + "\n- a.swift:1"
    await model.edit(Turn(id: "u", role: .user, text: "Fix it\n\n" + comments), at: .start)
    let edit = try #require(model.editing)
    #expect(edit.draft.text == "Fix it" && edit.rest == comments && model.draft.text == "half a thought")
    let row = ChatPick.Row(
        title: "#7", note: "", insert: "#7 ", section: .issues, symbol: "", extra: ChatExtra(word: "#7", kind: .issue))
    model.mentioned(row, inEdit: true)
    #expect(model.editing?.draft.extras.map(\.word) == ["#7"] && model.draft.extras.isEmpty)
    model.keepDraft()
    #expect(ChatDraft.kept("s", in: app).text == "half a thought")
}

/// The files go back to where the message's own turn began, also when a turn the chat went back from began near it.
@Test func theTurnOfAMessageIsTheOneThatBeganWithIt() {
    func mark(_ id: String, _ at: Double) -> SessionTurns.Mark {
        .init(
            id: id, session: "s", tree: "t", head: "h", folder: "/tmp", prompt: "",
            at: Date(timeIntervalSince1970: at))
    }
    let marks = [mark("new", 200), mark("left", 100.2), mark("first", 10)]   // newest first
    #expect(ChatEdit.mark(marks, at: Date(timeIntervalSince1970: 99))?.id == "left")
    #expect(ChatEdit.mark(marks, at: Date(timeIntervalSince1970: 201))?.id == "new")
    #expect(ChatEdit.mark(marks, at: Date(timeIntervalSince1970: 900)) == nil)
}

/// A version the chat left stands under the message sent after it, which took its place, however often it was changed.
@Test func theVersionsLeftStandUnderWhatReplacedThem() {
    func left(_ id: String, _ at: Double) -> EarlierChat {
        .init(conversation: id, at: Date(timeIntervalSince1970: at), answers: 1, files: 0)
    }
    let turns = turns("uaua")   // sent at 0 and 20
    let found = ChatEdit.versions([left("a", 12), left("b", 15), left("c", 99)], turns)
    #expect(found.mapValues { $0.map(\.conversation) } == ["u2": ["a", "b"]])
}

@Test(arguments: [
    (2, 3, "Earlier version: 2 answers, 3 files"), (2, 0, "Earlier version: 2 answers"), (0, 0, "Earlier version")
])
func anEarlierVersionSaysWhatItHeld(answers: Int, files: Int, words: String) {
    #expect(ChatVersionLine.words(.init(conversation: "a", at: Date(), answers: answers, files: files)) == words)
}

/// The chat holds only the start of a long message, which isn't what was asked: unread, it can't be edited.
@MainActor @Test func aMessageThatCantBeReadWholeIsNotEdited() async {
    _ = NSApplication.shared   // the banner that says why looks for a window
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app)   // no daemon answers
    await model.edit(Turn(id: "u", role: .user, text: "The start of a long…"), at: .start)
    #expect(model.editing == nil)
}
