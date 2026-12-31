import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// Agents Overview's list, and the one field of the page.

private func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }

/// A draft the user said something about, with a picture.
@MainActor private func withWords(passedOn: Bool, files: [String] = ["/like-this.png"]) throws -> (
    AppModel, OverviewModel
) {
    var said = [TreeTalk(who: .user, words: "Closer to the name", draft: 1, files: files)]
    if passedOn { said.append(TreeTalk(who: .manager, words: "Put it beside the name.", draft: 1)) }
    var draft = TreeDraft(words: "Where should it be?", options: [])
    draft.made = ago(20)
    for at in said.indices { said[at].at = ago(passedOn ? 10 - Double(at) : 0) }   // else it would ask again
    let (app, model) = try withADraft([draft], talk: said)
    if passedOn {
        changeGoal(app, "share") { $0.tasks[0].state = .working }
        let jump = try #require(app.sessions.firstIndex { $0.id == "jump" })
        (app.sessions[jump].status, app.sessions[jump].statusAt) = (.working, ago(3))
    }
    return (app, model)
}

/// A task that got stuck hasn't finished: the manager is at it first, and then it asks the user.
@MainActor @Test(arguments: [true, false]) func aStuckTaskIsNeverDone(managers: Bool) throws {
    let (app, model) = madeUpGoals()
    var task = madeTask("typo", "Fix the typo", state: .stuck)
    (task.chat, task.agent, task.note, task.allowed) = ("jump", "codex", "Its chat is gone.", true)
    var tree = madeTree("one", "One", .running, [task])
    (tree.asked, tree.changed) = (managers ? Date() : ago(20), ago(10))
    app.land(TreesEvent(trees: app.trees + [tree]))
    let made = stage(app, model), desk = made.desk
    #expect(!desk.finished.contains { $0.session.id == "jump" })
    #expect((tree.asks(in: app.workbench.overviewChat) == .stuck(1)) == !managers)
    let work = desk.works.first { $0.id == "one/typo" }
    #expect((work != nil) == managers)
    #expect(TaskLook(task, in: tree, made) == (managers ? .init(.works, "With the manager") : .init(.asks, "Stuck")))
}

/// The manager's row says what waits for the user, and what it is at itself while it works.
@MainActor @Test func theManagersRowSaysWhatWaits() throws {
    let (app, model) = try withADraft([TreeDraft(words: "Where should it be?", options: [])])
    let at = try #require(app.sessions.firstIndex { $0.role == .overview })
    func says() -> String { ManagerRow.says(app, stage(app, model).desk.needs).words }
    #expect(says() == "Codex has a draft for you.")
    let ask = try #require(madeUpGoals().app.session("ask"))
    app.sessions.append(ask)
    #expect(says() == String(localized: "\(2) things are waiting for you."))
    changeGoal(app, "share") { $0.tasks[0].talk = [.init(who: .user, words: "Larger", draft: 1)] }
    #expect(says() == "Claude Code needs you.")
    app.sessions.removeAll { $0.id == "ask" }
    #expect(says() == "Nothing is waiting for you.")
    app.sessions[at].status = .working
    #expect(says() == "Working")
    app.sessions[at].status = .idle
    changeGoal(app, "share") { $0.state = .paused }
    #expect(says() == "Paused. What runs finishes, nothing new starts.")
    app.settings.apply([SettingKeys.overviewTalk.key: "off"])
    #expect(says() == "Off")
}

/// What the manager asks about a task has that task's name in the list. In its conversation it is the last message, and
/// the field under it takes the answer.
@MainActor @Test func theManagersQuestionIsItsLastMessage() throws {
    let (app, model) = try withWords(passedOn: false), place = OverviewPlace()
    changeGoal(app, "share") {
        $0.questions = [TreeQuestion(id: 1, text: "Which picture did you mean?", choices: [], holds: ["share"])]
    }
    let desk = stage(app, model).desk, need = try #require(desk.needs.first)
    #expect(desk.works.allSatisfy { $0.task == nil })   // it waits for the user and nobody else
    #expect(NeedRow.name(need) == "Share a station" && NeedRow.asks(need, app) == "Which picture did you mean?")
    #expect(place.now(desk.needs, app) == .goal("share") && OverviewPlace.Page.goal("share").hint(app) == "Your answer")
    let page = pageWords(app, model, place)
    #expect(page.contains("Which picture did you mean?") && page.contains("Not Now"))
}

/// A row under Working keeps its place while its agent goes from one thing to the next.
@MainActor @Test func theRowsAtWorkKeepTheirPlaces() throws {
    let (app, model) = madeUpGoals()
    let names = try #require(app.sessions.firstIndex { $0.id == "empty" })
    changeGoal(app, "stations") { $0.tasks[1].chat = nil }
    app.sessions[names].createdAt = ago(500)
    func rows() -> [String] { stage(app, model).desk.works.map(\.id) }
    #expect(rows() == ["empty", "names"])
    app.sessions[names].statusAt = Date()
    #expect(rows() == ["empty", "names"])
}

/// Pictures pasted into a field go with the words and leave it with them. What isn't sent comes back whole.
@MainActor @Test func aFieldTakesPictures() throws {
    let dial = try madePicture("dial", bar: 40), board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let field = OverviewField()
    var sent: [Said] = [], blank = 0
    field.onSend = { [unowned field] in sent.append(field.said) }
    field.onBlank = { blank += 1 }
    field.submit()
    #expect(field.isEmpty && sent.isEmpty)
    field.prompt.onReturn?("")   // ↩ with nothing typed is for what the page asks
    #expect(blank == 1 && sent.isEmpty)

    board.clearContents()
    board.setString("a dial", forType: .string)
    #expect(field.prompt.onPaste?(board) == false && field.files.isEmpty)   // words go into the text
    board.clearContents()
    board.writeObjects([URL(fileURLWithPath: dial) as NSURL])
    #expect(field.prompt.onPaste?(board) == true && field.files == [dial] && !field.isEmpty)
    field.submit()   // a picture alone says something too
    field.text = "Like this"
    field.submit()
    #expect(sent == [Said(files: [dial]), Said(words: "Like this", files: [dial])])
    field.said = Said(words: "and larger")
    #expect(field.text == "and larger" && field.files.isEmpty && !field.isEmpty)
    var left = field.said
    left.putBack(sent[1])
    #expect(left == Said(words: "Like this and larger", files: [dial]))
    field.said = Said()
    #expect(field.isEmpty && field.text.isEmpty)
}
