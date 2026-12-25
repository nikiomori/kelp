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

/// The words go to the field, what was typed waits, and × brings it back. Only what was typed is kept for a restart.
@MainActor @Test func editingAMessageKeepsWhatWasTyped() async throws {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app)
    model.draft = ChatDraft(text: "half a thought")
    let comments = CommentSend.heading + "\n- a.swift:1"
    await model.edit(Turn(id: "u", role: .user, text: "Fix it\n\n" + comments), at: .start)
    let edit = try #require(model.editing)
    #expect(edit.draft.text == "Fix it" && edit.rest == comments && edit.former.text == "half a thought")
    model.draft = edit.draft
    model.keepDraft()
    #expect(ChatDraft.kept("s", in: app).text == "half a thought")
    await model.edit(Turn(id: "v", role: .user, text: "Another"), at: .start)
    #expect(model.editing?.former.text == "half a thought", "not the words of the first one edited")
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
