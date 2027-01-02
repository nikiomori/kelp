import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinRoutines
@_spi(Window) @testable import KelpKit

// What Agents Overview comes back to by itself, on its page.

private func plan(_ id: String, every: Routine.Every = .weekdays, once: Date? = nil, on: Bool = true) -> Routine {
    Routine(
        id: id, name: id, repoId: "r", agent: "claude", prompt: "x", every: every, enabled: on, chore: .overview,
        once: once, allProjects: true)
}

/// The page lists what is still to come, the soonest first: not a project's routines, nor what came once.
@Test func laterIsWhatIsStillToCome() throws {
    let now = Date(), sync = Routine.artifactSync(repoId: "r")
    let project = Routine(id: "p", name: "p", repoId: "r", agent: "claude", prompt: "x")
    let event = RoutinesEvent(
        routines: [
            project, sync, plan("far", once: now.addingTimeInterval(20 * 86400)),
            plan("near", once: now.addingTimeInterval(60)), plan("came", once: now.addingTimeInterval(-60)),
            plan("off", on: false)
        ], runs: [])
    #expect(event.later(now: now).map(\.id) == ["near", "far"])
}

/// When it comes: the next day for what repeats, a weekday within six days and a date after for a single time. While
/// Overview is off no next time is promised.
@MainActor @Test func aRowSaysWhenItComes() throws {
    let calendar = Calendar.current
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15)))   // a Thursday
    func at(_ day: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 9)))
    }
    let friday = try at(25), monday = try at(28),
        later = try #require(calendar.date(byAdding: .day, value: 21, to: monday))
    let nine = Routine.clock(540), shortDay = Date.FormatStyle.dateTime.weekday(.abbreviated)
    #expect(
        LaterRow.when(plan("a"), now: now) == "Weekdays at \(nine) · next \(friday.formatted(shortDay))")
    #expect(LaterRow.when(plan("a"), on: false, now: now) == "Weekdays at \(nine)")
    #expect(!LaterRow.when(plan("a", every: .hourly), now: now).contains("next"))
    #expect(
        LaterRow.when(plan("a", once: monday), now: now) == "Once · \(monday.formatted(shortDay.hour().minute()))")
    #expect(LaterRow.next(plan("a"), now: now) == "tomorrow, \(nine)")
    #expect(LaterRow.next(plan("a", every: .hourly), now: now).hasPrefix("today, "))
    #expect(
        LaterRow.next(plan("a", once: monday), now: now) == "\(monday.formatted(.dateTime.weekday(.wide))), \(nine)")
    #expect(
        LaterRow.next(plan("a", once: later), now: now)
            == "\(later.formatted(.dateTime.month(.abbreviated).day())), \(nine)")
    #expect(
        LaterRow.when(plan("a", once: later), now: now)
            == "Once · \(later.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
}

/// What it told by itself stands among the chats done today with its words, as news until it is looked at; an answer to
/// the user doesn't.
@MainActor @Test func whatOverviewToldIsAChatDoneToday() throws {
    let app = AppModel(), model = OverviewModel(app: app)
    var chat = Session(
        id: "ov", worktreeId: nil, cwd: "/", command: "claude", agent: "claude", status: .done, title: "Overview")
    (chat.role, chat.unread, chat.statusAt) = (.overview, true, Date())
    app.sessions = [chat]
    func tell(_ run: Routine.Run) {
        app.latest(RoutinesEvent.self).byKey[""] = RoutinesEvent(routines: [plan("What waits")], runs: [run])
    }
    #expect(model.told(beside: nil) == nil && chat.planned(app) == nil)

    var run = Routine.Run(routineId: "What waits", sessionId: "ov", due: Date())
    tell(run)   // its chat has ended the turn, and kelpd hasn't yet looked
    #expect(chat.planned(app)?.routine.name == "What waits")
    (run.outcome, run.ended, run.summary) = (.done, chat.statusAt, "Two wait for you.")
    tell(run)
    let card = try #require(model.told(beside: nil))
    #expect(card.session.summary == "Two wait for you." && card.session.isNews && card.project == "all projects")
    #expect(OverviewDesk([card], app: app, since: model.today).finished.map(\.id) == ["ov"])
    #expect(model.told(beside: "ov") == nil)

    // The user went on in the chat: the row keeps its words, and the new answer is no news of the row's.
    app.sessions[0].statusAt = Date().addingTimeInterval(60)
    #expect(model.told(beside: nil)?.session.isNews == false)
    app.sessions[0].status = .working
    #expect(model.told(beside: nil) == nil)
    app.sessions[0].status = .done
    run.outcome = .quiet
    tell(run)
    #expect(model.told(beside: nil) == nil)
    run.outcome = .done
    run.ended = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-60)
    tell(run)
    #expect(model.told(beside: nil) == nil)
}

/// Overview's question says who, when and what it is about, out of the words the daemon asked with.
@MainActor @Test(arguments: ["all projects", "web, in shop"]) func overviewsQuestionIsTakenApart(place: String) throws {
    let question = RoutineAsk.question(plan("What waits"), agent: "Claude Code", place: place)
    let ask = try #require(RoutineAsk(question))
    #expect(ask.agent == "Claude Code" && ask.when == "Weekdays at 9:00" && ask.place == place)
    #expect(ChatAsks.asks(ask) == "Allow this routine? Weekdays at 9:00, on your Claude Code plan.")
    let project = try #require(RoutineAsk(RoutineAsk.question(plan("p"), agent: "Codex")))
    #expect(project.place == nil && project.agent == "Codex")
}

/// A single time can be saved while it is still to come.
@MainActor @Test func aTimeThatPassedCantBeSaved() {
    #expect(RoutineForm(plan("a", once: Date().addingTimeInterval(60))).valid)
    #expect(!RoutineForm(plan("a", once: Date().addingTimeInterval(-60))).valid)
    #expect(RoutineForm(plan("a")).valid)
}
