import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// Agents Overview's one list: a task's steps in its place, what the manager did last, its questions, and pictures.

private func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }

@MainActor private func stage(_ app: AppModel, _ model: OverviewModel, _ place: OverviewPlace = .init()) -> Stage {
    Stage(
        app: app, model: model, place: place, answers: OverviewAnswers(),
        desk: OverviewDesk(model.cards, app: app, since: model.today), costs: nil, wide: true)
}

/// What the page says, drawn.
@MainActor private func words(_ app: AppModel, _ model: OverviewModel, _ place: OverviewPlace) -> String {
    let view = NSHostingView(
        rootView: OverviewView(app: app, model: model, place: place, field: OverviewField())
            .frame(width: 900, height: 1400))
    view.layoutSubtreeIfNeeded()
    return spoken(in: view).compactMap(\.spokenWords).joined(separator: "\n")
}

/// A draft the user said something about, with a picture.
@MainActor private func withWords(passedOn: Bool, files: [String] = ["/like-this.png"]) throws -> (
    AppModel, OverviewModel
) {
    var said = [TreeTalk(who: .user, words: "Closer to the name", draft: 1, files: files)]
    if passedOn { said.append(TreeTalk(who: .manager, words: "Put it beside the name.", draft: 1)) }
    var draft = TreeDraft(words: "Where should it be?", options: [])
    draft.made = ago(20)
    for at in said.indices { said[at].at = ago(passedOn ? 10 - Double(at) : 0) }   // unread for long, the draft would ask again
    let (app, model) = try withADraft([draft], talk: said)
    if passedOn {
        changeGoal(app, "share") { $0.tasks[0].state = .working }
        let jump = try #require(app.sessions.firstIndex { $0.id == "jump" })
        (app.sessions[jump].status, app.sessions[jump].statusAt) = (.working, ago(3))
    }
    return (app, model)
}

/// A click on a task opens its steps under it: what the user said, who has it now, and what comes next.
@MainActor @Test(arguments: [true, false])
func aTasksStepsOpenInItsPlace(passedOn: Bool) throws {
    let (app, model) = try withWords(passedOn: passedOn), place = OverviewPlace()
    let made = stage(app, model, place)
    let work = try #require(made.desk.works.first { $0.id == "share/share" }), task = try #require(work.task)
    let steps = TaskStep.way(task, in: try #require(work.tree), work: work, stage: made)
    #expect(steps.first?.words == "You looked at draft 1" && steps.first?.more == "“Closer to the name”")
    #expect(steps.first?.files == ["/like-this.png"])
    let after = [passedOn ? "The manager passed it on to Codex" : "The manager reads it", "Codex draws draft 2"]
    #expect(steps.dropFirst().map(\.words) == after + ["You look at it"])
    let marks: [TaskStep.Mark] = passedOn ? [.done, .done, .runs, .ahead] : [.done, .runs, .ahead, .ahead]
    #expect(steps.map(\.mark) == marks)
    #expect(work.does([]) == (passedOn ? "Draws draft 2" : "With the manager"))

    #expect(!words(app, model, place).contains("You looked at draft 1"))
    place.unfolded = [work.id]
    let open = words(app, model, place)
    #expect(open.contains("You looked at draft 1") && open.contains("You look at it"))
    #expect(OverviewRow.span(ago(3)) == "3 min" && OverviewRow.span(ago(0.5)) == "now")
}

/// A task that is built goes on to its merge, by whoever does that.
@MainActor
@Test(
    arguments: [
        (TreeTask.State.planned, true, ["Codex builds it", "The manager checks and merges it"]),
        (.working, true, ["The manager checks and merges it"]), (.working, false, ["You merge it"]),
        (.merging, true, [])
    ] as [(TreeTask.State, Bool, [String])])
func whatComesNextForATask(state: TreeTask.State, managed: Bool, ahead: [String]) throws {
    let (app, model) = madeUpGoals()
    app.settings.apply([SettingKeys.overviewMerges.key: .bool(managed)])
    var task = madeTask("typo", "Fix the typo", state: state)
    (task.chat, task.agent) = (state == .planned ? nil : "jump", "codex")
    task.allowed = true
    let tree = madeTree("one", "One", .running, [task])
    let steps = TaskStep.way(task, in: tree, work: OverviewWork(tree: tree, task: task), stage: stage(app, model))
    #expect(steps.filter { $0.mark == .ahead }.map(\.words) == ahead)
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
    guard let work else { return }
    #expect(work.does([]) == "With the manager")
    let steps = TaskStep.way(task, in: tree, work: work, stage: made)
    #expect(steps.map(\.words) == ["Stuck", "With the manager"] && steps.map(\.mark) == [.done, .runs])
}

/// The manager's line says what it did last in words, and what it is at while it works or waits.
@MainActor @Test func theManagersLineSaysWhatItDidLast() throws {
    let (app, model) = try withWords(passedOn: true)
    let at = try #require(app.sessions.firstIndex { $0.role == .overview })
    func says() -> String { OverviewManager(stage: stage(app, model)).said.words }
    app.sessions[at].turnAt = nil
    #expect(says() == "Passed your words about “Share a station” on to Codex")
    changeGoal(app, "share") { tree in
        var next = TreeDraft(words: "It is beside it now", options: [])
        (next.number, next.made) = (2, Date() + 1)
        tree.tasks[0].drafts?.append(next)
    }
    #expect(says() == "Gave you Codex’s draft 2 of “Share a station”")
    app.sessions[at].turnAt = Date() + 5
    #expect(says() == "Answered you")
    app.sessions[at].status = .working
    #expect(says() == "Working")
    app.sessions[at].status = .waiting
    #expect(says() == "Asks you something")
    app.sessions[at].status = .idle
    changeGoal(app, "share") { $0.state = .paused }
    #expect(says() == "Paused. What runs finishes, nothing new starts.")
    app.land(TreesEvent(trees: []))
    app.sessions.remove(at: at)
    #expect(says() == "Write what needs doing, and it splits it into tasks.")
}

/// What the manager asks about a task is a card with that task's name, a field and Send.
@MainActor @Test func theManagersQuestionIsACard() throws {
    let (app, model) = try withWords(passedOn: false), place = OverviewPlace()
    changeGoal(app, "share") {
        $0.questions = [TreeQuestion(id: 1, text: "Which picture did you mean?", choices: [], holds: ["share"])]
    }
    let desk = stage(app, model).desk, need = try #require(desk.needs.first)
    #expect(desk.works.allSatisfy { $0.task == nil })   // it waits for the user and nobody else
    #expect(NeedRow.name(need) == "Share a station" && NeedRow.verb(need) == "Asks you")
    let page = words(app, model, place)
    for part in ["Which picture did you mean?", "Your answer", "Send"] { #expect(page.contains(part), "\(part)") }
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
    var sent: [Said] = []
    field.onSend = { sent.append($0) }
    field.submit()
    #expect(field.isEmpty && sent.isEmpty)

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
    field.take()
    #expect(field.isEmpty && field.text.isEmpty)
    field.text = "and larger"
    field.putBack(sent[1])
    #expect(field.text == "Like this and larger" && field.files == [dial])
}

/// With KELP_SHOT set, pictures of what opens in the list (`picture`).
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func whatOpensInTheListInPictures() async throws {
    let dial = try madePicture("dial", bar: 140), under = try madePicture("under", bar: 40)
    let (app, model) = try withWords(passedOn: true, files: [dial]), place = OverviewPlace(), field = OverviewField()
    place.unfolded = ["share/share"]
    field.text = "Like in these two"
    field.files = [dial, under]
    try await picture("steps", OverviewView(app: app, model: model, place: place, field: field))
    try await picture(
        "steps-narrow", OverviewView(app: app, model: model, place: place, field: OverviewField()), width: 380,
        height: 900)
    let (asks, theirs) = try withWords(passedOn: false)
    changeGoal(asks, "share") {
        $0.questions = [
            TreeQuestion(
                id: 1, text: "You wrote “like in the picture”, but there is no picture. Can you add it?", choices: [],
                holds: ["share"])
        ]
    }
    let answer = OverviewPlace()
    answer.drafts["share"] = .init(said: Said(words: "This one", files: [under]))
    try await picture("question", OverviewView(app: asks, model: theirs, place: answer, field: OverviewField()))
}
