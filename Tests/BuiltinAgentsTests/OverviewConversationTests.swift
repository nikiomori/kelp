import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The conversations of Agents Overview's page, put together of what the agents' own chats and the goals keep.

private typealias Turn = SessionConversation.Turn

private func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }
private func turn(_ role: SessionConversation.Role, _ text: String, _ minutes: Double) -> Turn {
    Turn(id: "\(minutes)", role: role, text: text, at: ago(minutes))
}

/// News from Kelp, as an agent's log has it.
private func news(_ tree: String, _ text: String, _ minutes: Double) -> Turn {
    var turn = turn(.did, text, minutes), note = ChatNotice(.message, text, from: "Task tree")
    note.fromId = tree
    turn.note = note
    return turn
}

/// A goal at work, "The wind in tide": the manager was told of it, Claude did its part, Codex asked back and is at it.
@MainActor private func theWind() throws -> (app: AppModel, model: OverviewModel, turns: [String: [Turn]]) {
    let (app, model) = madeUpGoals()
    var tree = madeTree(
        "windwind-1", "The wind in tide", .running,
        [
            madeTask("room", "Make room on the card", state: .merged, chat: "alerts", number: 12),
            madeTask("dial", "Draw the wind dial", needs: ["room"], state: .working, agent: "codex", chat: "jump"),
            madeTask("send", "Send their wind", needs: ["room"], allowed: true),
            madeTask("say", "Say it in the forecast", needs: ["dial", "send"], allowed: true)
        ])
    (tree.words, tree.made, tree.asked, tree.changed) = ("Show the wind too", ago(60), ago(60), ago(5))
    app.land(TreesEvent(trees: [tree]))
    app.sessions.removeAll { ["ask", "merge"].contains($0.id) }
    let room = try #require(app.sessions.firstIndex { $0.id == "alerts" })
    app.sessions[room].statusAt = ago(41)
    let jump = try #require(app.sessions.firstIndex { $0.id == "jump" })
    (app.sessions[jump].status, app.sessions[jump].statusAt, app.sessions[jump].running) = (
        .working, ago(3), "npm test"
    )
    app.sessions[jump].summary = ""   // a turn begins without the last one's words
    let brief = TaskBrief(title: "Draw the wind dial", words: "Draw it.", wrote: "Show the wind too")
    return (
        app, model,
        [
            "ov": [
                turn(.user, "What is in tide?", 90), turn(.agent, "One card.", 89),
                turn(.user, "Show the wind too\n\n" + TreeAbout.goal(project: "tide", after: nil).line(tree.id), 60),
                turn(.did, "Ran a command", 59), turn(.agent, "Let me look.", 59),
                turn(.agent, "It is four tasks. Claude makes room first.", 58),
                news("windwind", "room is merged", 40),
                turn(.agent, "Room is there. Codex draws the dial.", 39),
                news("0a1b2c3d", "merged", 30),
                turn(.agent, "Something else is done.", 29),
                turn(.user, "In knots?\n\n" + TreeAbout.tree.line(tree.id), 20), turn(.agent, "I tell Codex.", 19)
            ],
            "alerts": [turn(.user, brief.message(telling: "x"), 57), turn(.agent, "There is **room** now.", 41)],
            "jump": [
                turn(.user, brief.message(telling: "x"), 38), turn(.agent, "Knots or metres?", 25),
                turn(.user, TaskTold.backStart + "use metres." + TaskTold.backEnd + ".", 18),
                turn(.agent, "Metres it is.", 17), turn(.user, "And a thin hand", 10)
            ]
        ]
    )
}
private func said(_ lines: [TalkLine]) -> [String] {
    lines.map { line in
        let who =
            switch line.who {
            case .user: "you"
            case .manager: "manager"
            case .agent(let id): id
            }
        return who + (line.to.map { " to " + $0 } ?? "") + (line.task.map { " (\($0))" } ?? "") + ": " + line.words
    }
}

/// A goal is one conversation: what the user wrote, and what the manager and each agent said since, in that order.
/// What was done in between, news from Kelp and other goals stay out of it.
@MainActor @Test func aGoalIsOneConversation() throws {
    let (app, _, turns) = try theWind(), talk = Talk(app: app, reader: TalkReader(turns))
    #expect(
        said(talk.goal(app.trees[0])) == [
            "you: Show the wind too", "manager: It is four tasks. Claude makes room first.",
            "claude (room): There is **room** now.", "manager: Room is there. Codex draws the dial.",
            "codex (dial): Knots or metres?", "you: In knots?", "manager: I tell Codex.",
            "manager to codex: use metres.", "codex (dial): Metres it is.", "you: And a thin hand"
        ])
    // Of an agent whose chat Kelp can't read it has the last words, and the goal's own from the manager.
    app.sessions.removeAll { $0.id == "jump" }
    changeGoal(app, "windwind-1") { $0.told = "Codex is at the dial." }
    #expect(
        said(Talk(app: app, reader: TalkReader()).goal(app.trees[0])) == [
            "you: Show the wind too", "claude (room): An alert an hour before.", "manager: Codex is at the dial."
        ])
}

/// The manager's conversation has all that was said to it, and under its answer the goals it made of that.
@MainActor @Test func theManagersConversationShowsWhatItMade() throws {
    let (app, _, turns) = try theWind(), lines = Talk(app: app, reader: TalkReader(turns)).manager()
    #expect(
        said(lines).prefix(4) == [
            "you: What is in tide?", "manager: One card.", "you: Show the wind too",
            "manager: It is four tasks. Claude makes room first."
        ])
    #expect(lines.map(\.made).filter { !$0.isEmpty } == [["windwind-1"]] && lines[3].made == ["windwind-1"])
    #expect(!said(lines).contains { $0.contains("is merged") || $0.contains("task tree") })
    // A goal still waiting for its start is asked about under it, and isn't there twice.
    changeGoal(app, "windwind-1") { $0.state = .draft }
    #expect(Talk(app: app, reader: TalkReader(turns)).manager().allSatisfy { $0.made.isEmpty })
}

/// A task's conversation begins with what the user wrote and what the manager made of it for its agent.
@MainActor @Test func aTasksConversation() throws {
    let (app, _, turns) = try theWind(), tree = app.trees[0], talk = Talk(app: app, reader: TalkReader(turns))
    #expect(
        said(talk.task(tree.tasks[1], tree)) == [
            "you: Show the wind too", "manager to codex: Draw the wind dial", "codex: Knots or metres?",
            "manager to codex: use metres.", "codex: Metres it is.", "you: And a thin hand"
        ])
    let alone = try #require(app.session("alerts"))
    #expect(said(talk.chat(alone)) == ["claude: There is **room** now."])
}

/// A draft and what the user said to it stand in its task's conversation, but for the one that is asked about now.
@MainActor @Test func draftsStandInTheConversation() throws {
    var first = TreeDraft(words: "Where should it be?", options: [.init(name: "At the top", picture: "/top.png")])
    var second = TreeDraft(words: "It is beside it now", options: [])
    (first.made, second.made) = (ago(50), ago(20))
    var talk = [
        TreeTalk(who: .user, words: "Closer to the name", draft: 1, files: ["/like-this.png"]),
        TreeTalk(who: .manager, words: "Put it beside the name.", draft: 1)
    ]
    (talk[0].at, talk[1].at) = (ago(40), ago(39))
    let app = try withADraft([first, second], talk: talk).app, tree = app.trees[0]
    // The agent's own words of the time say the same as its draft.
    let turns = ["jump": [turn(.user, "x", 60), turn(.agent, "I drew it.", 49)]]
    func lines(_ but: Int?) -> [TalkLine] {
        Talk(app: app, reader: TalkReader(turns)).task(tree.tasks[0], tree, but: but)
    }
    let all = lines(2)
    #expect(
        said(all).suffix(4) == [
            "you: x", "codex: Where should it be?", "you: Closer to the name",
            "manager to codex: Put it beside the name."
        ])
    #expect(all.suffix(3).map(\.files) == [["/top.png"], ["/like-this.png"], []])
    #expect(said(lines(nil)).last == "codex: It is beside it now")
}

/// The page draws what was said, who is at work and for how long, and the way to the goal's tasks.
@MainActor @Test func theGoalsPageSaysAllOfIt() throws {
    let (app, model, turns) = try theWind(), place = OverviewPlace(.goal("windwind-1"), reader: TalkReader(turns))
    let page = pageWords(app, model, place)
    for part in [
        "The wind in tide", "tide, 1 of 4 done", "Tasks", "Show the wind too", "to Codex", "Draw the wind dial",
        "Metres it is.", "Runs the tests", "3 min", "At Work"
    ] { #expect(page.contains(part), "\(part)") }
    #expect(!page.contains("Then, at the same time"))
    place.showsTasks = true
    let tasks = pageWords(app, model, place)
    for part in ["First", "Then, at the same time", "At the end", "Starts next", "Waits for 2 others"] {
        #expect(tasks.contains(part), "\(part)")
    }
    // With no room for both it is one at a time.
    let narrow = pageWords(app, model, place, width: 560)
    #expect(narrow.contains("At the end") && !narrow.contains("At Work") && narrow.contains("at work"))
    place.showsWork = true
    let work = pageWords(app, model, place, width: 560)
    #expect(work.contains("At Work") && !work.contains("At the end"))
}

/// A card says what its agent reports, or else what it was seen to do, and its plan's steps. Without either it has the
/// agent's last words.
@MainActor @Test func aCardSaysWhatItsAgentDoes() throws {
    let (app, model) = madeUpGoals(), at = try #require(app.sessions.firstIndex { $0.id == "empty" })
    let turns = [turn(.user, "Make it clearer", 9), turn(.agent, "I put a **picture** there first.", 8)]
    let place = OverviewPlace(reader: TalkReader(["empty": turns]))
    func words() -> String { pageWords(app, model, place) }
    (app.sessions[at].status, app.sessions[at].running, app.sessions[at].summary) = (.working, "npm test", "")
    #expect(OverviewWork.does(app.sessions[at]) == "Runs the tests")
    #expect(words().contains("I put a picture there first."))
    app.sessions[at].plan = SessionPlan([.init("Read the page", .done), .init("Drawing the picture", .now)])
    #expect(words().contains("Read the page") && words().contains("Drawing the picture"))
    #expect(!words().contains("I put a picture there first."))
    (app.sessions[at].plan, app.sessions[at].summary) = (nil, "Moves the picture up")
    #expect(OverviewWork.does(app.sessions[at]) == "Moves the picture up" && words().contains("Moves the picture up"))
    #expect(!words().contains("I put a picture there first."))
}

/// The user's bubble holds what they said, in the agent's own question too. What Kelp told the agent isn't theirs.
@MainActor @Test func onlyTheUsersWordsAreTheirs() throws {
    let app = AppModel()
    app.upsert(Session(id: "a", cwd: "/tmp", command: "claude", agent: "claude"))
    var answer = turn(.did, "Which blue? Dark", 7), empty = turn(.did, "Which size?", 6)
    (answer.note, empty.note) = (ChatNotice(.answered, "Which blue?"), ChatNotice(.answered, "Which size?"))
    answer.note?.answer = "Dark"
    let turns = [
        turn(.user, "Make it blue", 9), turn(.agent, "Let me ask.", 8), answer, empty, turn(.agent, "Done.", 5),
        turn(.user, TaskTold.followStart + "CI check \"test\" failed on this branch.", 4), turn(.agent, "Fixed.", 3),
        turn(.user, Session.goOnText, 2), turn(.agent, "Going on.", 1)
    ]
    let talk = Talk(app: app, reader: TalkReader(["a": turns]))
    #expect(
        said(talk.chat(try #require(app.session("a")))) == [
            "you: Make it blue", "claude: Let me ask.", "claude: Which blue?", "you: Dark", "claude: Which size?",
            "claude: Done.", "claude: Fixed.", "claude: Going on."
        ])
    // One the agent has on record is drawn from there.
    var picture = turn(.user, "[Image #1] " + TreeAbout.onlyPicture + "\n\n" + TreeAbout.tree.line("windwind-1"), 1)
    picture.steps = [.init(tool: "", detail: "", id: "p", pictures: 1)]
    let line = Talk(app: app, reader: TalkReader(["a": [picture]])).chat(try #require(app.session("a"))).first
    #expect(line?.words == "" && line?.pictures == [ChatPicture(step: "p", index: 0)])
}

/// The page keeps the chats it shows and the few it showed last. The others are let go, and read again when shown.
@MainActor @Test func chatsOutOfSightAreLetGo() async throws {
    let app = AppModel(), reader = TalkReader(), others = (1...TalkReader.kept).map { "\($0)" }
    reader.read(["shown": "", "left": ""], app)
    weak var shown = reader.model("shown", app)
    weak var left = reader.model("left", app)
    for id in others.dropLast() { reader.read(["shown": "", id: ""], app) }
    #expect(shown != nil && left != nil)
    reader.read(["shown": "", others[others.count - 1]: ""], app)
    #expect(left != nil)
    reader.read(["shown": "", "more": ""], app)
    #expect(try await waitFor { left == nil })
    #expect(shown != nil)
}

/// What was sent just now stands where it was said, once: words that never come back in the agent's chat stay there
/// and don't slide under what came later.
@MainActor @Test func whatWasSentStandsAtItsTime() {
    func line(_ who: TalkLine.Who, _ words: String, _ minutes: Double) -> TalkLine {
        TalkLine(id: words, who: who, words: words, at: ago(minutes))
    }
    let lines = [line(.user, "One", 9), line(.manager, "Yes", 8), line(.manager, "Done", 2)]
    #expect(
        Talk.adding([line(.user, "One", 9), line(.user, "Dark", 5)], to: lines).map(\.words)
            == ["One", "Yes", "Dark", "Done"])
    #expect(Talk.adding([line(.user, "One", 1)], to: lines).map(\.words) == ["One", "Yes", "Done", "One"])   // again
}

/// What was begun on the page of a goal, a task or a chat that goes away is in the manager's field.
@MainActor @Test(arguments: [OverviewPlace.Page.goal("one"), .task("one", "share"), .lone("one")])
func whatWasBegunOutlivesItsPage(page: OverviewPlace.Page) {
    let place = OverviewPlace(page)
    place.keep(Said(words: "Beside the name"), on: page)
    place.leave(["two"])
    #expect(place.page == page)
    place.leave(["one"])
    #expect(place.page == .manager && place.drafts[page.key] == nil && place.drafts[""]?.words == "Beside the name")
}

/// A question that comes up while the goal's tasks are shown is there to read: the field answers it.
@MainActor @Test func aQuestionComesBeforeTheTasks() throws {
    let (app, model, turns) = try theWind(), place = OverviewPlace(.goal("windwind-1"), reader: TalkReader(turns))
    place.showsTasks = true
    changeGoal(app, "windwind-1") {
        $0.questions = [TreeQuestion(id: 1, text: "Knots or metres?", choices: ["Knots", "Metres"], holds: ["say"])]
    }
    let page = pageWords(app, model, place)
    #expect(page.contains("Knots") && page.contains("Not Now") && !page.contains("Then, at the same time"))
}

/// With KELP_SHOT set, pictures of the conversations (`picture`).
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func theConversationsInPictures() async throws {
    let (app, model, turns) = try theWind(), place = OverviewPlace(.manager, reader: TalkReader(turns))
    func shoot(_ name: String, width: CGFloat = 1044, height: CGFloat = 760) async throws {
        try await picture(
            name, OverviewView(app: app, model: model, place: place, field: OverviewField()), width: width,
            height: height)
    }
    try await shoot("talk-manager")
    place.show(.goal("windwind-1"))
    try await shoot("talk-goal")
    try await shoot("talk-goal-narrow", width: 560)
    place.showsTasks = true
    try await shoot("talk-order")
    place.show(.task("windwind-1", "dial"))
    try await shoot("talk-task")
    place.show(.manager)
    try await shoot("talk-manager-narrow", width: 560)
    app.land(
        OverviewIdeasEvent(ideas: [
            .init(
                repoId: "harbour-api", title: "Make the tests on main pass again",
                why: "One fails since last night. A name was missed in the rename.", words: "Fix it"),
            .init(
                repoId: "tide", title: "Merge two pull requests that are ready",
                why: "Green since yesterday, and they touch different files.",
                pulls: [.init(number: 141, title: "A", head: "a"), .init(number: 143, title: "B", head: "b")]),
            .init(
                repoId: "tide", title: "Put the winter opening hours on the page",
                why: "You wrote on Tuesday that they change next Monday.", words: "Put them there")
        ]))
    try await shoot("talk-ideas")
    place.showsWork = true
    try await shoot("talk-work-narrow", width: 420)
}
