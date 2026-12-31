import AppKit
import Core
import DesignKit
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// The manager's look at the pull requests and their merges, on Agents Overview's page: the lists, the page of merges,
// and a task's whole way.

/// Four tasks of "tide" on their way in: three that go in together, and one that changes the same file as #142.
@MainActor func withMerges(proof: TreeProof? = nil) -> (app: AppModel, model: OverviewModel) {
    let (app, model) = madeUpGoals()
    func task(_ id: String, _ title: String, _ agent: String, _ number: Int, checked: Double) -> TreeTask {
        var task = madeTask(id, title, state: .merging, agent: agent, chat: "c-" + id, number: number)
        var check = TreeCheck(head: "\(number)\(number)")
        (check.words, check.at, check.passed) = ("It is as the draft says.", ago(checked), 5)
        task.check = check
        return task
    }
    var tasks = [
        task("alerts", "Alerts for high water", "claude", 139, checked: 4),
        task("share", "Share a station", "claude", 141, checked: 3),
        task("numbers", "Bigger numbers", "codex", 142, checked: 2),
        task("night", "Colours for night", "codex", 138, checked: 1)
    ]
    for at in 0..<3 {
        tasks[at].check?.joint = 150
        tasks[at].check?.ends = now.addingTimeInterval(110)
    }
    tasks[3].check?.after = 142
    tasks[1].approved = TreeDraftOK(
        draft: 2, option: "Beside the name", parts: [.init(name: "Also as a picture", isOn: true)])
    tasks[1].approved?.at = ago(30)
    tasks[1].built = TreeBuilt(files: 6, added: 212, removed: 18, at: ago(11))
    tasks[1].check?.words = "All 3 points of the draft are there"
    tasks[1].proof = proof
    tasks[1].proof?.made = ago(7)
    var rename = madeTask("rename", "Rename stations", state: .working, chat: "names")
    rename.repoId = "harbour-api"
    var typo = madeTask("typo", "Fix the typo", state: .merged, chat: "jump")
    typo.repoId = "site"
    app.sessions.removeAll { ["ask", "merge", "alerts", "empty"].contains($0.id) }
    app.sessions += tasks.map { task in
        var s = Session(
            id: task.chat ?? "", worktreeId: "w-tide", cwd: "/tmp/og/tide", command: "x", agent: task.agent ?? "",
            status: .done, createdAt: ago(300), title: task.title, summary: "Done.")
        var follow = PRFollow(
            number: task.number ?? 0, title: task.title, url: "https://github.com/o/tide/pull/\(task.number ?? 0)",
            base: "main", project: "tide")
        (follow.state, follow.byManager) = (.ready, true)
        (s.statusAt, s.follow) = (ago(9), follow)
        return s
    }
    if let jump = app.sessions.firstIndex(where: { $0.id == "jump" }) { app.sessions[jump].landed = ago(1) }
    app.land(TreesEvent(trees: [madeTree("four", "Four things", .running, tasks + [rename, typo])]))
    return (app, model)
}

private let now = Date()
private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

@MainActor private func stage(_ app: AppModel, _ model: OverviewModel, _ place: OverviewPlace = .init()) -> Stage {
    Stage(
        app: app, model: model, place: place, answers: OverviewAnswers(),
        desk: OverviewDesk(model.cards, app: app, since: model.today), costs: nil, wide: true)
}

/// What the manager found right is no question for the user: it is at work, by where it stands in the line.
@MainActor @Test func aMergeOfTheManagersIsAtWork() throws {
    let (app, model) = withMerges(), place = OverviewPlace(), made = stage(app, model, place)
    #expect(made.desk.needs.isEmpty && made.desk.finished.map(\.id) == ["jump"])   // that one is in main
    #expect(made.desk.lines.map(\.project) == ["tide"])
    let line = try #require(made.desk.lines.first)
    #expect(line.now.map(\.task.number) == [139, 141, 142] && line.next.map(\.task.number) == [138])
    #expect(line.holds(line.next[0]) == 142)
    #expect(made.merge(app.session("c-share"))?.words == "Merging")
    #expect(made.merge(app.session("c-night"))?.words == "Merges next")
    #expect(made.merge(app.session("names")) == nil && made.desk.atWork == 5)
    made.merge(app.session("c-share"))?.show()
    #expect(place.page == .merges)

    // Not looked at yet, it has no place in the line, and a click shows how far it is.
    changeGoal(app, "four") { $0.tasks[1].check = TreeCheck(head: "141141") }
    let now = stage(app, model, place)
    #expect(now.merge(app.session("c-share"))?.words == "The manager checks it")
    now.merge(app.session("c-share"))?.show()
    #expect(place.page == .task("four", "share"))
    place.leave(["four"])
    #expect(place.page == .desk)
}

/// With no joint pull request the oldest goes in alone, and the others wait for it.
@MainActor @Test func theOldestGoesInAlone() throws {
    let (app, model) = withMerges()
    changeGoal(app, "four") { tree in for at in 0..<4 { tree.tasks[at].check?.joint = nil } }
    let line = try #require(stage(app, model).desk.lines.first)
    #expect(line.now.map(\.task.number) == [139] && line.next.map(\.task.number) == [141, 142, 138])
    #expect(!line.isTogether && MergeStage.now(line) == "Merging")
    #expect(line.next.allSatisfy { line.holds($0) == nil })   // #142 isn't what goes in now
}

@Test(
    arguments: [(nil, "Testing together"), (110, "Testing together, 2 min left"), (-5, "Testing together")]
        as [(Double?, String)])
@MainActor func howLongTheJointTestsTake(left: Double?, says: String) throws {
    let (app, _) = withMerges(), now = Date()
    changeGoal(app, "four") { $0.tasks[0].check?.ends = left.map { now.addingTimeInterval($0) } }
    #expect(MergeStage.now(try #require(MergeLine.all(app).first), at: now) == says)
}

/// A project with nothing in the line says what was merged there, or what is still on its way to it.
@Test(
    arguments: [
        (0, [], nil), (1, [.working], "Nothing in line. 1 merged today."),
        (0, [.working], "Nothing in line. “Rename” is still being written."),
        (0, [.merging], "Nothing in line. The manager checks “Rename”.")
    ] as [(Int, [TreeTask.State], String?)])
@MainActor func aProjectWithNothingInLine(merged: Int, works: [TreeTask.State], says: String?) {
    #expect(MergeStage.idle(merged: merged, works: works.map { madeTask("r", "Rename", state: $0) }) == says)
}

/// The last step of a task's way is what goes on with it now.
@Test(
    arguments: [
        (.merging, true, "Merging with 2 others", "One test run for all 3, about 2 minutes left", .runs),
        (.merging, false, "The manager checks it", nil, .runs), (.merged, true, "Merged", nil, .done),
        (.ready, true, "You merge it", nil, .asks), (.stuck, true, "Stuck", "No network", .asks),
        (.working, false, "The manager sent it back", "Claude is changing it", .runs)
    ] as [(TreeTask.State, Bool, String, String?, TaskStep.Mark)])
@MainActor func whatGoesOnWithATask(
    state: TreeTask.State, checked: Bool, words: String, more: String?, mark: TaskStep.Mark
) throws {
    let (app, _) = withMerges()
    changeGoal(app, "four") { tree in
        (tree.tasks[1].state, tree.tasks[1].note) = (state, state == .stuck ? "No network" : nil)
        if !checked { tree.tasks[1].check = TreeCheck(head: "141141") }
        if state == .working { tree.tasks[1].check?.back = ago(1) }
    }
    let task = try #require(app.trees.first?["share"])
    let steps = TaskStep.all(task, agent: "Claude", lines: MergeLine.all(app)), last = try #require(steps.last)
    #expect(last.words == words && last.more == more && last.mark == mark)
    #expect(steps.dropLast().allSatisfy { $0.mark == .done })
}

/// The one that waits says for which.
@MainActor @Test func theNextOneSaysWhatItWaitsFor() throws {
    let (app, _) = withMerges(), task = try #require(app.trees.first?["night"])
    let last = TaskStep.all(task, agent: "Codex", lines: MergeLine.all(app)).last
    #expect(last == TaskStep(mark: .runs, words: "Merges next", more: "Same file as #142"))
}

/// Each page says all of it: who goes in with whom, and what became of a task from the draft on.
@MainActor @Test func theMergesAndATasksWayAreTold() throws {
    let (app, model) = withMerges(proof: TreeProof(before: "/b.png", after: "/a.png", video: "/v.mp4"))
    let place = OverviewPlace()
    func words(_ page: OverviewPlace.Page) -> String {
        place.show(page)
        let view = NSHostingView(
            rootView: OverviewView(app: app, model: model, place: place).frame(width: 1200, height: 900))
        view.layoutSubtreeIfNeeded()
        return spoken(in: view).compactMap(\.spokenWords).joined(separator: "\n")
    }
    let merges = words(.merges)
    for part in [
        "4 pull requests are on their way", "Testing together", "#139", "#141", "#142", "#138", "Same file as #142",
        "1 merged today", "“Rename stations” is still being written", "#138 waits, it changes the same file as #142"
    ] { #expect(merges.contains(part), "\(part)") }
    let task = words(.task("four", "share"))
    for part in [
        "tide, pull request #141", "Open the Pull Request", "You approved draft 2",
        "Beside the name, Also as a picture", "Claude Code built it", "6 files, +212 −18",
        "Pictures and a video are in", "All 3 points of the draft are there, all 5 checks passed",
        "Merging with 2 others", "Before", "After", "Video"
    ] { #expect(task.contains(part), "\(part)") }
}

/// The menu says who merges a pull request, as Helpers has it set.
@Test(arguments: [(true, "No draft. The manager merges it"), (false, "No draft. You merge it")])
func whoMergesIsSaid(managed: Bool, says: String) {
    #expect(TreeTask.Landing.pull.meaning(managed: managed) == says)
}

@Test(arguments: [(11.2, "0:12"), (75, "1:15"), (0, nil), (.nan, nil)] as [(Double, String?)])
func howLongAVideoIs(seconds: Double, says: String?) { #expect(ProofVideo.clock(seconds) == says) }

/// With KELP_SHOT set, pictures of the merges and of a task's way (`picture`). KELP_SHOT_VIDEO names a video for it.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func theMergesInPictures() async throws {
    let proof = TreeProof(
        before: try madePicture("before", bar: 40), after: try madePicture("after", bar: 236),
        video: ProcessInfo.processInfo.environment["KELP_SHOT_VIDEO"])
    let (app, model) = withMerges(proof: proof)
    for (name, page) in [("merges", .merges), ("task", .task("four", "share"))] as [(String, OverviewPlace.Page)] {
        for (kind, width, height) in [("", 1044, 640), ("-narrow", 620, 1500)] as [(String, CGFloat, CGFloat)] {
            let view = OverviewView(app: app, model: model, place: OverviewPlace(page), field: OverviewField())
            try await picture(name + kind, view, width: width, height: height)
        }
    }
}
