import AppKit
import Core
import DesignKit
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// The goals on Agents Overview's page: what stands where, what is on the stage, and what an answer there does.

private let now = Date()
private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

/// A task that is to be done, with the OK once it is anything but planned.
func madeTask(
    _ id: String, _ title: String, _ done: String = "It shows", needs: [String] = [],
    state: TreeTask.State = .planned, agent: String = "claude", chat: String? = nil, number: Int? = nil,
    allowed: Bool? = nil
) -> TreeTask {
    var task = TreeTask(id: id, title: title, words: title, done: done, needs: needs, agent: agent)
    (task.state, task.chat, task.number) = (state, chat, number)
    task.allowed = allowed ?? (state != .planned)
    return task
}

func madeTree(
    _ id: String, _ title: String, repo: String = "tide", _ state: TaskTree.State, _ tasks: [TreeTask],
    changed: Double = 5
) -> TaskTree {
    var tree = TaskTree(repoId: repo, words: "I want this: " + title)
    (tree.id, tree.title, tree.state, tree.tasks, tree.revision) = (id, title, state, tasks, tasks.count)
    (tree.made, tree.asked, tree.changed) = (ago(changed + 60), ago(changed + 1), ago(changed))
    return tree
}

/// Three projects with a goal to say OK to, one at work, one whose plan changed, a question, a pull request to merge, a
/// task that is no goal's, and two chats that are done.
@MainActor func madeUpGoals() -> (app: AppModel, model: OverviewModel) {
    let app = AppModel(builtins: [])
    app.settings.apply([
        SettingKeys.overviewTalk.key: .string("everywhere"), SettingKeys.overviewAgent.key: .string("grok")
    ])
    app.repos = ["tide", "harbour-api", "site"].map { Repo(id: $0, name: $0, path: "/tmp/og/\($0)") }
    app.worktrees = app.repos.map { Worktree(id: "w-" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
    func chat(
        _ id: String, _ title: String, in repo: String, _ status: AgentStatus, _ summary: String = "",
        agent: String = "claude", minutes: Double, running: String? = nil
    ) -> Session {
        var s = Session(
            id: id, worktreeId: "w-" + repo, cwd: "/tmp/og/" + repo, command: agent, agent: agent, status: status,
            createdAt: ago(400), title: title, summary: summary)
        (s.statusAt, s.running) = (ago(minutes), running)
        return s
    }
    var merge = chat(
        "merge", "Say when the next high water is", in: "tide", .done,
        "High water stands on the card with its time and how long until then.", agent: "codex", minutes: 40)
    var follow = PRFollow(
        number: 132, title: merge.title, url: "https://github.com/o/tide/pull/132", base: "main", project: "tide")
    (follow.state, follow.since, follow.passed, follow.checks) = (.ready, ago(40), 5, 5)
    merge.follow = follow
    var manager = chat(
        "ov", "Overview", in: "tide", .idle, "Two tasks of “Easy to read, day and night” need your OK again",
        agent: "grok", minutes: 3)
    (manager.role, manager.worktreeId) = (.overview, nil)
    app.sessions = [
        chat(
            "ask", "Faster first screen", in: "tide", .waiting, "Allow xcrun simctl boot \"iPhone 18\"?",
            minutes: 50),
        merge, manager,
        chat("names", "Rename stations", in: "harbour-api", .working, minutes: 8, running: "Reading 1,042 names"),
        chat("empty", "Clearer empty page", in: "site", .working, minutes: 12, running: "Editing Empty.swift"),
        chat("jump", "Fix the scroll jump", in: "site", .done, "It stays where it was.", agent: "codex", minutes: 200),
        chat("alerts", "Alerts for high water", in: "tide", .done, "An alert an hour before.", minutes: 120)
    ]
    var harbour = madeTree(
        "harbour", "People at the harbour use it", .draft,
        [
            madeTask("split", "Split the page’s script", "Makes room for three at once"),
            madeTask("mine", "Your own station first", "Tap a star, and the page opens there", needs: ["split"]),
            madeTask(
                "heights", "Heights you can read", "4.1 m, with its time under it", needs: ["split"], agent: "codex"),
            madeTask(
                "offline", "Opens without a network", "Flight mode on, and it opens as usual", needs: ["split"],
                agent: "codex"),
            madeTask(
                "tomorrow", "Tomorrow’s tide", "One tap away, and the next turn is right",
                needs: ["mine", "heights", "offline"])
        ], changed: 180)
    harbour.words = "I want people at the harbour to really use this: their own station first, tomorrow’s tide too."
    harbour.questions = [
        TreeQuestion(
            id: 1, text: "Where do the tide times come from?",
            choices: [
                "Real, for one day: You say which day, and the page counts on from it",
                "Made up: It builds with them, and the page says they are examples",
                "I have a tide table: You give it the file"
            ], holds: ["tomorrow"])
    ]
    let stations = madeTree(
        "stations", "Every station reports", repo: "harbour-api", .running,
        [
            madeTask("one", "Read them all", state: .merged, number: 88),
            madeTask("two", "Rename stations", needs: ["one"], state: .working, chat: "names")
        ]
            + (3...7).map { madeTask("t\($0)", "Part \($0)", needs: ["two"], allowed: true) }, changed: 90)
    var night = madeTree(
        "night", "Easy to read, day and night", .running,
        [
            madeTask("curve", "Soft curve on the tide card", state: .merged, number: 131),
            madeTask("file", "Colours in a file of their own", "App and widget show the same black", agent: "codex"),
            madeTask(
                "colours", "Colours for night", "The widget is dark after sunset too", needs: ["file"], agent: "codex"),
            madeTask("widget", "The widget says it too", needs: ["curve", "colours"], allowed: true)
        ])
    night.told = "“Colours for night” got stuck: the widget can’t read the app’s colours. It is two tasks now."
    app.land(TreesEvent(trees: [harbour, stations, night]))
    let model = OverviewModel(app: app)
    model.dayStart = ago(600)
    for s in app.sessions where s.role != .overview {
        model.history[s.id] = [.init(at: ago(300), status: .working), .init(at: s.since, status: s.status)]
    }
    return (app, model)
}

@MainActor func changeGoal(_ app: AppModel, _ id: String, _ edit: (inout TaskTree) -> Void) {
    var trees = app.trees
    for i in trees.indices where trees[i].id == id {
        let changed = trees[i].changed
        edit(&trees[i])
        if trees[i].changed != changed, trees[i].state != .done { trees[i].changed = changed }
    }
    app.land(TreesEvent(trees: trees))
}

/// What needs the user is one list, the longest wait first, and everything else has one place: a goal with its tasks'
/// chats under it, a chat of no goal's, or what is done today.
@MainActor @Test func eachGoalAndChatHasOnePlace() throws {
    let (app, model) = madeUpGoals()
    func desk() -> OverviewDesk { OverviewDesk(model.cards, app: app, since: model.today) }
    #expect(desk().needs.map(\.id) == ["harbour", "ask", "merge", "night"])
    #expect(desk().needs.map(NeedRow.verb) == ["Plan", "Allow", "Merge", "Plan, 2 changed"])
    #expect(desk().goals.map(\.id) == ["stations"] && desk().singles.map(\.id) == ["empty"])
    #expect(desk().finished.map(\.id) == ["alerts", "jump"] && desk().ended.isEmpty && desk().atWork == 2)

    // Its agent makes the plan now: nothing to say OK to yet, and it counts as at work.
    app.sessions[2].status = .working
    app.sessions[2].turnAt = ago(200)
    #expect(desk().planned.contains("harbour") && desk().goals.map(\.id).contains("harbour"))
    #expect(!desk().needs.map(\.id).contains("harbour"))
    app.sessions[2].status = .idle

    // A chat that failed at a task that is stuck is the goal's to tell, and one restarted still stands under it.
    app.sessions[3].status = .error
    #expect(desk().needs.map(\.id).contains("names"))
    changeGoal(app, "stations") { $0.tasks[1].state = .stuck }
    #expect(!desk().needs.map(\.id).contains("names"))
    let stuck = try #require(desk().needs.first { $0.id == "stations" })
    #expect(NeedRow.verb(stuck) == "Stuck")
    // At work on its own once its task is taken out, and done like any other.
    app.sessions[3].status = .working
    changeGoal(app, "stations") { $0.tasks[1].state = .dropped }
    #expect(desk().singles.map(\.id) == ["empty", "names"])
    app.sessions[3].status = .done
    #expect(desk().finished.map(\.id).contains("names"))
    changeGoal(app, "stations") { $0.tasks[1].state = .merged }
    #expect(!desk().finished.map(\.id).contains("names"))
    changeGoal(app, "stations") { $0.tasks[1].state = .working }
    app.sessions[3].status = .error
    var again = app.sessions[3]
    (again.id, again.status, again.was) = ("names2", .working, ["names"])
    app.sessions[3] = again
    #expect(app.chat(of: app.trees[1].tasks[1])?.id == "names2" && desk().singles.map(\.id) == ["empty"])

    // All merged, it is done today, with none of its chats beside it.
    changeGoal(app, "stations") { tree in
        for i in tree.tasks.indices { tree.tasks[i].state = .merged }
        (tree.state, tree.changed) = (.done, now)
    }
    #expect(desk().ended.map(\.id) == ["stations"] && desk().goals.isEmpty)
    #expect(desk().finished.map(\.id) == ["alerts", "jump"])
    changeGoal(app, "stations") { $0.changed = ago(3000) }
    #expect(desk().ended.isEmpty)
    // Gone on with after that, a chat of its is done today on its own.
    let last = try #require(app.sessions.firstIndex { $0.id == "names2" })
    app.sessions[last].status = .done
    model.history["names2"] = [.init(at: ago(20), status: .working)]
    #expect(desk().finished.map(\.id).contains("names2"))
    // One the user stopped is nowhere.
    changeGoal(app, "night") { $0.state = .stopped }
    #expect(desk().needs.map(\.id) == ["harbour", "ask", "merge"])
}

/// The question on the stage stays there while others come and go. Answered or put off, the one after it comes up, and
/// one put off comes back once it asks something else.
@MainActor @Test func theNextQuestionComesUpByItself() throws {
    let (app, model) = madeUpGoals()
    var needs: [OverviewNeed] { OverviewDesk(model.cards, app: app, since: model.today).needs }
    let place = OverviewPlace()
    var sent: Set<String> = []
    func stage() -> String? {
        let all = needs
        guard let at = place.stop(in: all, done: { sent.contains($0.id) }) else { return nil }
        place.hold(all[at], at: at)
        return all[at].id
    }
    #expect(stage() == "harbour")
    place.show(needs[1])
    #expect(stage() == "ask")
    app.sessions[4].status = .waiting   // the newest question goes to the list's end
    app.sessions[4].statusAt = ago(500)   // and this one, waiting longer, over all of them
    #expect(needs.first?.id == "empty" && stage() == "ask")
    app.sessions[0].status = .working   // answered in its own chat
    #expect(stage() == "merge")
    sent = ["merge"]
    #expect(stage() == "night")
    place.putOff(try #require(needs.last))
    #expect(stage() == "empty")
    place.putOff(needs[0])
    #expect(stage() == "harbour")
    place.putOff(try #require(needs.first { $0.id == "harbour" }))
    #expect(stage() == nil)
    changeGoal(app, "night") { $0.revision += 1 }
    #expect(stage() == "night")
    place.putOff(try #require(needs.first { $0.id == "night" }))
    // Planned again as it was, it is asked about anew.
    changeGoal(app, "harbour") { $0.asked = ago(180.5) }
    #expect(stage() == "harbour")

    // A goal's page is a step in. A plan awaited there takes the stage once it is whole, unless it is answered.
    place.show(.goal("harbour"))
    place.arrive(needs) { _ in true }
    #expect(place.page == .goal("harbour"))
    place.drafts["harbour"] = .init(words: "and the wi")   // their ↩ is for these words, not for the plan
    place.arrive(needs) { _ in false }
    #expect(place.page == .goal("harbour"))
    place.drafts["harbour"]?.words = " "
    place.isTyping = true   // in the field, about to write
    place.arrive(needs) { _ in false }
    #expect(place.page == .goal("harbour"))
    place.isTyping = false
    let steps = place.steps
    place.arrive(needs) { _ in false }
    #expect(place.page == .desk && stage() == "harbour" && !place.back())
    #expect(place.steps == steps)   // nobody went there, so it takes no keyboard
    place.show(.goal("night"))
    place.arrive(needs) { _ in false }   // what changed in a goal at work waits in the list
    #expect(place.page == .goal("night") && place.back() && place.page == .desk)
}

/// The OK takes out what was clicked and answers what was picked, for the tasks as they were read, and nothing that was
/// allowed before.
@MainActor @Test func oneOKCoversWhatWasRead() {
    let app = madeUpGoals().app
    var draft = OverviewPlace.Draft()
    (draft.out, draft.picked) = (["heights", "gone"], [1: " Made up ", 9: "no such question"])
    let ok = GoalAsks.ok(app.trees[0], draft)
    #expect(ok.id == "harbour" && ok.revision == 5 && ok.without == ["heights"] && ok.answers == [1: "Made up"])
    draft.out = ["widget", "file"]
    #expect(GoalAsks.ok(app.trees[2], draft).without == ["file"])
}

/// ‹ and › go round the questions that aren't answered, and the one shown keeps its place among them.
@MainActor @Test func theArrowsSkipWhatIsAnswered() throws {
    let (app, model) = madeUpGoals(), place = OverviewPlace(), answers = OverviewAnswers()
    answers.moved = .distantPast
    let stage = Stage(
        app: app, model: model, place: place, answers: answers,
        desk: OverviewDesk(model.cards, app: app, since: model.today), costs: nil, wide: true)
    let needs = stage.desk.needs
    answers.act(needs[1], app: app) { true }
    let first = try #require(stage.at(needs[0]))
    #expect(first.index == 0 && first.count == 3)
    first.go(1)
    #expect(place.chosen == "merge")
    let answered = try #require(stage.at(needs[1]))   // still shown for a moment
    #expect(answered.index == 1 && answered.count == 4)
}

/// A goal that is gone takes its page with it, and only its own. That takes no keyboard: nobody went anywhere.
@MainActor @Test func aGoalThatIsGoneLeavesTheStage() {
    let place = OverviewPlace(.goal("night")), steps = place.steps
    place.leave(["harbour"])
    #expect(place.page == .goal("night"))
    place.leave(["harbour", "night"])
    #expect(place.page == .desk && place.steps == steps)
    place.show(.today)
    place.leave(["night"])
    #expect(place.page == .today)
}

/// Not Now ends the following of a pull request nobody waits for. A goal waits for its own, which is asked about again.
@MainActor @Test func aGoalsPullRequestIsOnlyPutOff() throws {
    let app = madeUpGoals().app
    var chat = try #require(app.session("merge"))
    #expect(ChatToMerge.asksOnce(chat, app))
    changeGoal(app, "stations") { ($0.tasks[1].state, $0.tasks[1].chat) = (.ready, "merge") }
    #expect(!ChatToMerge.asksOnce(chat, app))
    changeGoal(app, "stations") { $0.state = .stopped }
    #expect(ChatToMerge.asksOnce(chat, app))
    chat.follow?.state = .review
    #expect(!ChatToMerge.asksOnce(chat, app))
}

/// The way out of a goal's page names the question only while one waits.
@MainActor @Test func theWayBackSaysWhereItLeads() {
    let (app, model) = madeUpGoals(), place = OverviewPlace()
    let stage = Stage(
        app: app, model: model, place: place, answers: OverviewAnswers(),
        desk: OverviewDesk(model.cards, app: app, since: model.today), costs: nil, wide: true)
    place.show(.goal("reports"))
    #expect(stage.back.words == "Back to the Question")
    stage.desk.needs.forEach(place.putOff)
    #expect(stage.back.words == "Close")
    stage.back.go()
    #expect(place.page == .desk)
}

/// Words on their way leave the field, so ↩ twice sends them once. Those that didn't arrive come back.
@MainActor @Test func wordsLeaveTheFieldOnTheirWay() {
    let (app, model) = madeUpGoals(), place = OverviewPlace(), tree = app.trees[1]
    let stage = Stage(
        app: app, model: model, place: place, answers: OverviewAnswers(),
        desk: OverviewDesk([], app: app, since: model.today), costs: nil, wide: true)
    place.drafts[tree.id] = .init(words: "Show the wind", out: ["t3"])
    #expect(stage.take(tree) == "Show the wind" && stage.take(tree).isEmpty)
    stage.giveBack("Show the wind", tree)
    #expect(place.drafts[tree.id] == .init(words: "Show the wind", out: ["t3"]))
    _ = stage.take(tree)
    place.drafts[tree.id]?.words = "in knots"
    stage.giveBack("Show the wind", tree)
    #expect(place.drafts[tree.id]?.words == "Show the wind in knots")
}

/// A command is announced over its box, and anything else is asked as everywhere.
@MainActor
@Test(
    arguments: [
        ("Allow npm test?", "It wants to run a command:", "npm test"),
        ("Allow editing “a.swift”?", "Allow editing?", "a.swift"), ("Which one?", "Which one?", nil)
    ] as [(String, String, String?)])
func aCommandIsAnnounced(asks: String, says: String, box: String?) {
    let (words, detail) = ChatAsks.permission(asks)
    #expect(words == says && detail == box)
}

/// A task stands a column after the last thing it builds on, and one alone in its column beside the middle of those.
@Test func tasksStandInTheOrderTheyStart() {
    let tasks = [
        madeTask("a", "A"), madeTask("b", "B", needs: ["a"]), madeTask("c", "C", needs: ["a"]),
        madeTask("d", "D", needs: ["c", "gone"]), madeTask("e", "E")
    ]
    let places = TreePlaces(tasks)
    #expect(places.columns == 3 && places.rows == 2)
    #expect(places.of["a"] == .init(column: 0, down: 0.25) && places.of["e"] == .init(column: 0, down: 0.75))
    #expect(places.of["b"] == .init(column: 1, down: 0.25) && places.of["c"] == .init(column: 1, down: 0.75))
    #expect(places.of["d"] == .init(column: 2, down: 0.75))
    #expect(TreePlaces([]).columns == 0)
}

/// The line under the drawing says how the tasks will go.
@MainActor
@Test(arguments: [
    ([madeTask("a", "A"), madeTask("b", "B", needs: ["a"])], "They start one after another."),
    ([madeTask("a", "A"), madeTask("b", "B")], "Those side by side start at the same time."),
    (
        [madeTask("a", "A"), madeTask("b", "B", needs: ["a"]), madeTask("c", "C", needs: ["a"])],
        "“A” starts at once, then those side by side at the same time."
    )
])
func theHintSaysHowTheTasksGo(tasks: [TreeTask], says: String) {
    #expect(GoalAsks.hint(tasks) == says + " Click a task to leave it out.")
    #expect(GoalAsks.hint(tasks, inColumns: false) == "Click a task to leave it out.")
}

/// Each task's card says where it stands.
@MainActor @Test func aCardSaysWhereItsTaskStands() throws {
    let app = madeUpGoals().app
    var tree = app.trees[0]
    tree.state = .running
    for i in tree.tasks.indices { tree.tasks[i].allowed = true }
    func says(_ id: String) throws -> String {
        let task = try #require(tree[id])
        return TreeDrawing.Look(task, in: tree, chat: app.chat(of: task)).words
    }
    #expect(try says("split") == "Starts next")
    #expect(try says("mine") == "After “Split the page’s script”")
    #expect(try says("tomorrow") == "After “Your own station first” and 2 others")
    for id in ["split", "mine", "heights", "offline"] {
        let at = try #require(tree.tasks.firstIndex { $0.id == id })
        (tree.tasks[at].state, tree.tasks[at].number) = (.merged, 141 + at)
    }
    #expect(try says("split") == "Merged, #141" && says("tomorrow") == "Waits for your answer")
    tree.tasks[1].state = .ready
    #expect(try says("mine") == "You merge it, #142")
    (tree.tasks[1].state, tree.tasks[1].note) = (.stuck, "The widget can’t read them")
    #expect(try says("mine") == "Stuck: The widget can’t read them")
    (tree.tasks[1].state, tree.tasks[1].chat) = (.working, "names")
    #expect(try says("mine") == "Reading 1,042 names")
    tree.tasks[1].chat = "ask"
    #expect(try says("mine") == "Needs you, #142")
    #expect(GoalWork.words(tree, dollars: 1.9) == "3 of 5 merged, 1 at work, $1.90 so far.")
    tree.state = .paused
    #expect(GoalWork.words(tree, dollars: 0) == "Paused. 3 of 5 merged, 1 at work.")
}

@MainActor
@Test(
    arguments: [
        ("Made up: It builds with them", "Made up", "It builds with them"), ("At 9:00", "At 9:00", nil),
        ("Odd: ", "Odd: ", nil)
    ] as [(String, String, String?)])
func aChoiceSaysWhatFollows(choice: String, name: String, why: String?) {
    let parts = StageChoices.parts(choice)
    #expect(parts.name == name && parts.why == why)
}

/// Tasks that build on nothing are no goal. New, they wait for the user in the chat they came from. Kept for later they
/// are one row there. Started, each stands by itself: by its name until its agent begins, and then as its chat.
@MainActor @Test func tasksThatBuildOnNothingStandByThemselves() throws {
    let (app, model) = madeUpGoals()
    func desk() -> OverviewDesk { OverviewDesk(model.cards, app: app, since: model.today) }
    var two = madeTree(
        "two", "Two things", .draft,
        [madeTask("share", "Share a station"), madeTask("typo", "Typo on the pricing page")])
    #expect(NewTasks.places(two, app) == "in tide")
    two.tasks[1].repoId = "site"
    app.land(TreesEvent(trees: app.trees + [two]))
    let need = try #require(desk().needs.first { $0.id == "two" })
    #expect(need.isNewTasks && NeedRow.verb(need) == "New" && NeedRow.name(need) == "2 new tasks")
    #expect(NewTasks.places(two, app) == "in 2 projects")
    changeGoal(app, "two") { $0.questions = [TreeQuestion(id: 1, text: "Which plan?", choices: [], holds: [])] }
    #expect(desk().needs.first { $0.id == "two" }.map(NeedRow.verb) == "Plan")   // a question is asked on its page
    changeGoal(app, "two") { $0.questions = [] }

    changeGoal(app, "two") { $0.state = .later }
    #expect(desk().kept.map(\.id) == ["two"] && !desk().needs.map(\.id).contains("two"))
    #expect(desk().goals.map(\.id) == ["stations"] && desk().next.isEmpty)

    changeGoal(app, "two") { tree in
        tree.state = .running
        for i in tree.tasks.indices { tree.tasks[i].allowed = true }
        (tree.tasks[0].state, tree.tasks[0].chat) = (.working, "empty")
    }
    #expect(desk().goals.map(\.id) == ["stations"] && desk().kept.isEmpty)
    #expect(desk().singles.map(\.id) == ["empty"] && desk().next.map(\.id) == ["typo"] && desk().atWork == 3)
    #expect(desk().finished.map(\.id).contains("alerts"))
    changeGoal(app, "two") { $0.tasks[0].chat = "alerts" }   // its turn is over, and its pull request not seen yet
    #expect(desk().singles.map(\.id).contains("alerts") && !desk().finished.map(\.id).contains("alerts"))

    changeGoal(app, "two") { tree in
        for (i, chat) in ["alerts", "jump"].enumerated() {
            (tree.tasks[i].state, tree.tasks[i].chat) = (.merged, chat)
        }
        (tree.state, tree.changed) = (.done, now)
    }
    #expect(desk().ended.isEmpty && desk().finished.map(\.id) == ["alerts", "jump"])
}

/// ↩ in the manager's chat starts new tasks that came or changed after the user's last message, once they have stood
/// there for a moment, while they are in sight and the manager rests.
@MainActor
@Test(
    arguments: [
        (.done, 6, 1, true, true),
        (.done, 4, 1, true, false),   // they came before the message
        (.working, 6, 1, true, false),
        (.done, 6, 0, true, false),   // they came just now
        (.done, 6, 1, false, false)
    ] as [(AgentStatus, Double, Double, Bool, Bool)])
func returnStartsOnlyTasksThatAnswerTheLastMessage(
    status: AgentStatus, said: Double, stood: Double, seen: Bool, starts: Bool
) {
    _ = NSApplication.shared   // no daemon takes the OK here, and the banner that says so looks for a window
    let app = BareApp().app
    var chat = Session(id: "ov", cwd: "/tmp", command: "claude", agent: "claude", status: status)
    (chat.role, chat.turnAt) = (.overview, now)
    app.sessions = [chat]
    app.land(TreesEvent(trees: [madeTree("one", "One", .draft, [madeTask("typo", "Typo")], changed: 5)]))
    let model = ChatModel(id: "ov", app: app), came = Date(timeIntervalSinceNow: -stood)
    model.show(
        .init(turns: [.init(id: "u", role: .user, text: "The other one", at: ago(said))], more: false, known: true))
    (model.tasksCame, model.endInSight) = (came, seen)
    #expect(model.newTasks.map(\.id) == ["one"])
    model.startNewTasks()
    #expect(model.tasksCame == (starts ? nil : came))
}

/// A goal is finished today, or on the day it was.
@MainActor @Test func aGoalSaysWhenItWasFinished() {
    let midnight = Calendar.current.startOfDay(for: now), before = midnight - 3600
    #expect(GoalWork.finished("tide", at: midnight, since: midnight) == "tide, finished today")
    let day = before.formatted(.dateTime.day().month(.wide))
    #expect(GoalWork.finished("tide", at: before, since: midnight) == "tide, finished \(day)")
}

@MainActor @Observable private final class Foot { var asks = false }
private struct FootPage: View {
    let foot: Foot
    @State private var words = ""
    var body: some View {
        FootLayout {
            StageField(hint: "Add something", words: $words) {}
            Button("Send") {}.fixedSize()
            if foot.asks { Button("Next Question, please") {}.fixedSize() }
        }
    }
}
/// The buttons go under the field where they don't fit beside it, and it stays the same field with its keyboard.
@MainActor @Test func aButtonThatComesLeavesTheField() async throws {
    let foot = Foot(), view = NSHostingView(rootView: FootPage(foot: foot))
    view.sizingOptions = []
    view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)   // never shown
    window.contentView = view
    func field() -> NSTextField? {
        view.layoutSubtreeIfNeeded()
        return view.allSubviews(of: NSTextField.self).first { $0.isEditable }
    }
    let first = try #require(field())
    window.makeFirstResponder(first)
    let beside = first.convert(first.bounds, to: view).width
    foot.asks = true
    #expect(try await waitFor(3) { (field()?.convert(first.bounds, to: view).width ?? 0) > beside })
    #expect(field() === first && first.currentEditor() != nil)
    for (width, inRow) in [(300, false), (700, true)] as [(CGFloat, Bool)] {
        let size = NSHostingController(rootView: FootPage(foot: foot)).sizeThatFits(
            in: NSSize(width: width, height: 900))
        #expect(size.width <= width && (size.height < first.frame.height * 3) == inRow, "\(size) at \(width)")
    }
}

/// The line over a pull request to merge has its size once GitHub said it.
@MainActor @Test func aPullRequestToMergeInALine() throws {
    var follow = try #require(madeUpGoals().app.session("merge")?.follow)
    #expect(ChatToMerge.line(follow, files: nil) == "#132 · all 5 checks passed")
    let files = [("a", 80, 2), ("b", 4, 10)].map { GitHub.ChangedFile(path: $0.0, additions: $0.1, deletions: $0.2) }
    #expect(ChatToMerge.line(follow, files: files) == "#132 · all 5 checks passed · 2 files, +84 −12")
    follow.passed = 4
    #expect(ChatToMerge.line(follow, files: []) == "#132 · 4 of 5 checks passed")
    follow.checks = 0
    #expect(ChatToMerge.line(follow, files: nil) == "#132")
}
