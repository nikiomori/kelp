import AppKit
import Core
import DesignKit
import Foundation
import SwiftUI
import TestSupport
import Testing
import os

@testable import BuiltinAgents
@testable import KelpKit

// MARK: The tab, on a made-up day

/// One chat of the made-up day.
private struct DayChat {
    var title: String, project: String, branch: String, status: AgentStatus, summary = "", agent = "claude"
    var files: [(String, Int, Int)] = [], dirty: [String] = []
    var pr: (Int, String, Int)?
    var work: [(Double, Double)] = []   // (minutes ago it started, minutes it worked)
    var running: String?
    var limit = false, subagents = 0
    var context: Int?

    /// The same chat with two or more of each count: the test host has no string catalog, so a picture would read
    /// "1 files" where Kelp says "1 file".
    var countedTwice: DayChat {
        var chat = self
        if chat.files.count == 1, let first = chat.files.first {
            chat.files.append((first.0 + ".orig", 4, 1))
        }
        if chat.work.count == 1, let (start, length) = chat.work.first {
            chat.work = [(start, length / 2), (start - length / 2 - 3, length / 2 - 3)]
        }
        return chat
    }
}

private let dayChats = [
    DayChat(
        title: "Migrate orders to the new schema", project: "shop-api", branch: "feat/orders-v2", status: .waiting,
        summary: "Delete the old orders_legacy table?",
        files: [("Sources/Orders.swift", 180, 30), ("Migrations/007.sql", 32, 10)],
        dirty: ["Sources/Orders.swift", "Migrations/007.sql"],
        work: [(470, 60), (380, 90), (240, 45), (150, 80), (60, 42)],
        context: 74),
    DayChat(
        title: "Fix the flaky CheckoutTests", project: "web-app", branch: "fix/checkout-flaky", status: .waiting,
        summary: "Allow Bash: npm run e2e -- --repeat 20", files: [("Tests/CheckoutTests.swift", 14, 3)],
        dirty: ["Tests/CheckoutTests.swift"], work: [(40, 12), (20, 17)], context: 31),
    DayChat(
        title: "Find why CI fails on main", project: "web-app", branch: "main", status: .working,
        work: [(30, 8), (12, 12)], running: "gh run view 1823 --log-failed", subagents: 2, context: 18),
    DayChat(
        title: "Update the install README", project: "docs", branch: "main", status: .working, agent: "codex",
        files: [("README.md", 36, 12)], dirty: ["README.md"], work: [(25, 25)], running: "Editing README.md"),
    DayChat(
        title: "Translate the payment page", project: "web-app", branch: "i18n/payment", status: .done,
        files: [("pay.json", 88, 30)], dirty: ["pay.json"], work: [(300, 70)], limit: true, context: 71),
    DayChat(
        title: "Cursor pagination for /orders", project: "shop-api", branch: "feat/pagination", status: .done,
        summary: "Added cursor pagination; the tests pass", files: [("Sources/Pages.swift", 148, 22)],
        dirty: ["Sources/Pages.swift"], work: [(420, 50), (330, 80), (200, 95)], context: 47),
    DayChat(
        title: "Cache for the catalog", project: "shop-api", branch: "feat/catalog-cache", status: .idle,
        summary: "Done, ready for review", files: [("Sources/Catalog.swift", 96, 18)],
        dirty: ["Sources/Catalog.swift"],
        work: [(110, 26)], context: 29),
    DayChat(
        title: "Docker image for staging", project: "shop-api", branch: "ci/docker-stage", status: .idle,
        summary: "Pushed; waiting for CI", files: [("Dockerfile", 31, 6)], pr: (209, "OPEN", 1), work: [(160, 40)]),
    DayChat(
        title: "Fixes after review of #204", project: "web-app", branch: "feat/cart-badges", status: .idle,
        summary: "Answered 2 review comments", files: [("Sources/Badge.swift", 54, 20)], pr: (211, "OPEN", 0),
        work: [(260, 52)], context: 39),
    DayChat(
        title: "Pagination in the admin", project: "shop-api", branch: "feat/admin-pages", status: .done,
        summary: "PR #205 merged", files: [("Sources/Admin.swift", 120, 31)], pr: (205, "MERGED", 0),
        work: [(520, 60)]),
    DayChat(
        title: "Typos in the docs", project: "docs", branch: "main", status: .exited, summary: "Committed to main",
        work: [(200, 12)])
]

/// The made-up day's work: each chat on its branch, at so many dollars a chat, Codex's from a plan that isn't read.
@MainActor private func madeUpWork() -> UsageTasks.Result {
    let today = OverviewModel.day(Date())
    return UsageTasks.Result(
        parts: dayChats.enumerated().map { i, chat in
            UsageTasks.Part(
                chat: "c\(i)", agent: chat.agent, session: "s\(i)", title: nil, project: chat.project,
                repo: chat.project, branch: chat.branch == "main" ? nil : chat.branch, model: "claude-opus-5-6",
                turns: i, api: chat.agent == "codex" ? nil : true, days: [.init(day: today, cost: Double(i) + 0.5)])
        }, committed: ["s10": Date()])
}

/// A day of eleven chats in three projects, each on a branch of its own, with their git, pull requests and history.
@MainActor private func madeUpDay() -> (AppModel, OverviewModel) {
    let app = AppModel(builtins: [])
    let now = Date()
    func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
    let projects = ["shop-api", "web-app", "docs"].map { Repo(id: $0, name: $0, path: "/tmp/ov/\($0)") }
    app.repos = projects
    let chats = dayChats.map(\.countedTwice)
    let model = OverviewModel(app: app)
    for (i, chat) in chats.enumerated() {
        let folder = "w\(i)", path = "/tmp/ov/\(chat.project)-\(i)"
        app.worktrees.append(Worktree(id: folder, repoId: chat.project, branch: chat.branch, path: path))
        var s = Session(
            id: "s\(i)", worktreeId: folder, cwd: path, command: chat.agent, agent: chat.agent, status: chat.status,
            createdAt: ago(600), title: chat.title, summary: chat.summary)
        s.running = chat.running
        if chat.limit { s.limitHit = LimitHit(kind: "5-hour", resets: "2:20pm", at: ago(230)) }
        if chat.subagents > 0 {
            s.subagentRuns = (0..<chat.subagents).map { Subagent(id: "a\($0)", kind: "Explore", task: nil) }
        }
        var changes: [SessionHistory.Change] = []
        for (start, length) in chat.work {
            changes.append(.init(at: ago(start), status: .working))
            changes.append(.init(at: ago(start - length), status: .done))
        }
        if chat.status == .waiting { changes[changes.count - 1].status = .waiting }
        if chat.status == .working { changes.removeLast() }
        if chat.status == .exited { changes.append(.init(at: ago(150), status: .exited)) }
        s.statusAt = changes.last?.at ?? ago(10)
        app.sessions.append(s)
        model.history[s.id] = changes
        if !chat.files.isEmpty {
            model.turns[s.id] = .init(
                files: chat.files.map { .init(path: $0.0, added: $0.1, removed: $0.2) }, seconds: 60)
        }
        var git = GitEvent(
            worktree: folder, changes: chat.dirty.map { FileChange(path: $0, index: " ", worktree: "M") },
            branches: BranchInfo(current: chat.branch, head: "abc", local: [], remote: [], merging: false))
        git.stats = nil
        app.land(git)
        if let pr = chat.pr {
            app.land(
                PREvent(
                    worktree: folder,
                    pr: .init(
                        number: pr.0, title: chat.title, url: "", author: "me", headRefName: chat.branch,
                        isDraft: false,
                        state: pr.1, checks: .init(passed: pr.2 == 0 ? 4 : 3, failed: pr.2))))
        }
        if let context = chat.context {
            app.land(ContextEvent(session: s.id, usage: .init(used: context * 2000, window: 200_000)))
        }
    }
    model.dayStart = ago(600)
    return (app, model)
}

/// Each chat has one place: it asks or failed, it finished today, or it is at work. Kelp's own chat asks here too, and
/// a chat that only stood by finished nothing.
/// With KELP_SHOT set it writes pictures of the pages, in the dark with KELP_SHOT_DARK.
@MainActor @Test func theStageGivesEachChatOnePlace() async throws {
    let (app, model) = madeUpDay()
    app.sessions.append(
        Session(
            id: "idle", worktreeId: "w0", cwd: "/", command: "claude", agent: "claude", status: .idle, title: "Stood by"
        ))
    var overview = Session(
        id: "ov", worktreeId: nil, cwd: "/", command: "claude", agent: "claude", status: .waiting, title: "Overview")
    (overview.role, overview.statusAt) = (.overview, Date())
    app.sessions.append(overview)
    func desk() -> OverviewDesk { OverviewDesk(model.cards, app: app, since: model.today) }
    let now = desk()
    // The longest wait first.
    #expect(now.needs.map(\.id) == ["s4", "s0", "s1", "ov"])   // "s4" stands at its plan's limit
    #expect(now.needs.map(NeedRow.verb) == ["Limit", "Answer", "Allow", "Answer"])
    #expect(now.singles.map(\.id) == ["s2", "s3"] && now.atWork == 2)
    #expect(Set(now.finished.map(\.id)) == Set((5...10).map { "s\($0)" }))
    let all = now.needs.map(\.id) + (now.singles + now.finished).map(\.id)
    #expect(Set(all).count == all.count)
    // Not looked at yet comes before the latest.
    let last = try #require(now.finished.last?.id)
    app.sessions[try #require(app.sessions.firstIndex { $0.id == last })].unread = true
    #expect(desk().finished.first?.id == last)
    // A failure needs the user too, with the questions.
    app.sessions[2].status = .error
    #expect(desk().needs.map(\.id).contains("s2") && !desk().singles.map(\.id).contains("s2"))
    app.sessions[2].status = .working
    // Told to go on at the reset, it is at work; handed on or put away, it is done with.
    app.sessions[4].continueAt = Date().addingTimeInterval(600)
    #expect(desk().singles.map(\.id).contains("s4") && !desk().needs.map(\.id).contains("s4"))
    app.sessions[4].continueAt = nil
    app.sessions[4].limitHit?.settled = true
    #expect(desk().finished.map(\.id).contains("s4") && !desk().needs.map(\.id).contains("s4"))
    app.sessions[4].limitHit?.settled = nil
    // A pull request seen through: at work while Kelp follows it, the user's once it's green, done with after Not Now.
    app.sessions[8].status = .done
    app.sessions[8].follow = PRFollow(number: 211, title: "Badges", url: "u", base: "main", project: "web-app")
    #expect(desk().singles.map(\.id).contains("s8") && !app.sessions[8].wantsYou && !app.sessions[8].isNews)
    app.sessions[8].follow?.state = .ready
    #expect(desk().needs.map(\.id).contains("s8") && !desk().singles.map(\.id).contains("s8"))
    app.sessions[8].follow = nil
    #expect(desk().finished.map(\.id).contains("s8"))

    model.work = madeUpWork()
    for page in [OverviewPlace.Page.desk, .today, .week] {
        try await picture("day-\(page)", OverviewView(app: app, model: model, place: OverviewPlace(page)))
    }
}

/// The page keeps inside the room it has, beside an open conversation too: the lists, and the head and the foot of
/// everything that can be on the stage.
@MainActor @Test(arguments: [824, 565, 300] as [CGFloat])
func thePageKeepsInsideTheTab(width: CGFloat) {
    let (app, model) = madeUpDay()
    model.work = madeUpWork()
    app.land(AgentPlacesEvent(places: [AgentPlaces(most: 8, isBusy: true, working: 8, waiting: 1)]))
    let (goals, theirs) = madeUpGoals()
    changeGoal(goals, "night") { ($0.state, $0.changed) = (.done, Date()) }
    app.sessions[5].status = .done
    app.sessions[5].follow = PRFollow(number: 211, title: "Badges", url: "u", base: "main", project: "web-app")
    app.sessions[5].follow?.state = .review
    var pages = [lists(app, model), lists(goals, theirs)]
    for (app, model) in [(app, model), (goals, theirs)] {
        let needs = OverviewDesk(model.cards, app: app, since: model.today).needs
        #expect(needs.count >= 3)
        pages += needs.map { on(.desk, $0, app, model) }
        pages += app.trees.map { on(.goal($0.id), nil, app, model) }
        pages += [OverviewPlace.Page.today, .week, .helpers].map { on($0, nil, app, model) }
    }
    let room = NSSize(width: width, height: 5000)
    for (at, page) in pages.enumerated() {
        let found = page.sizeThatFits(in: room).width
        #expect(found <= width + 0.01, "page \(at): \(found)")
    }
}

/// The stage in a narrow page, without the lists that scroll with it there.
@MainActor private func on(
    _ page: OverviewPlace.Page, _ need: OverviewNeed?, _ app: AppModel, _ model: OverviewModel
) -> NSHostingController<AnyView> {
    let stage = Stage(
        app: app, model: model, place: OverviewPlace(page), answers: OverviewAnswers(),
        desk: OverviewDesk(model.cards, app: app, since: model.today), costs: model.costs(with: model.cards),
        wide: false)
    return NSHostingController(rootView: AnyView(OverviewStage(stage: stage, need: need)))
}

/// The lists beside the stage, or under it.
@MainActor private func lists(_ app: AppModel, _ model: OverviewModel) -> NSHostingController<AnyView> {
    let stage = Stage(
        app: app, model: model, place: OverviewPlace(), answers: OverviewAnswers(),
        desk: OverviewDesk(model.cards, app: app, since: model.today), costs: nil, wide: false)
    return NSHostingController(rootView: AnyView(OverviewLists(stage: stage, field: nil, shown: nil)))
}

/// More finished chats than two rows hold fold behind a line that says how many; one not looked at yet is never folded
/// away.
@MainActor @Test func finishedChatsFoldPastTwoRows() {
    let (app, model) = madeUpDay()
    let made = model.cards[0]
    func height(_ count: Int, unread: Int = 0) -> CGFloat {
        let cards = (0..<count).map { i in
            var card = made
            card.session = Session(id: "f\(i)", cwd: "/", command: "claude", agent: "claude", status: .done, title: "t")
            card.session.unread = i < unread
            card.worked = true
            return card
        }
        let chats = VStack(spacing: 0) { FinishedChats(cards: cards, app: app) }
        return NSHostingView(rootView: chats.frame(width: 300)).fittingSize.height
    }
    let row = height(6) - height(3)
    #expect(row > 0 && height(1) == height(3) && height(4) == height(6))
    #expect(height(7) == height(6) + row)   // one more is shown rather than folded
    let line = height(8) - height(6)
    #expect(line > 0 && line < row && height(20) == height(8))
    #expect(height(20, unread: 9) == height(8) + row)
}

/// Past midnight the day is read anew, and until then yesterday's history isn't shown under today's labels. A read again
/// of the same day keeps what is shown.
@MainActor @Test func anotherDayIsReadAnew() {
    let (_, model) = madeUpDay()
    let today = model.since
    model.begin(since: today)
    #expect(!model.history.isEmpty)
    model.begin(since: today.addingTimeInterval(86400))
    #expect(model.history.isEmpty)
}

/// A read cancelled by the next status change leaves the page as it was: no error, the turns and the history kept. It
/// used to show the cancellation as a failure and empty every chat's last turn.
@MainActor @Test func aCancelledReadChangesNothing() async throws {
    let path = tmp().path + "/kelp-ov-\(getpid()).sock"
    let server = try Unix.listen(path)   // never accepted: nothing ever answers
    defer {
        close(server)
        unlink(path)
    }
    let (app, model) = madeUpDay()
    let client = try RPCClient(socket: path)
    defer { client.close() }
    app.daemon.use(client)
    let turns = model.turns.mapValues(\.seconds), days = model.history.count
    let read = Task { await model.load(since: model.since) }
    read.cancel()
    await read.value
    #expect(model.failed == nil && model.history.count == days && days > 0)
    #expect(model.turns.mapValues(\.seconds) == turns && !turns.isEmpty)
}

/// The history counts once it is in, though the turns are still read and that read is cut short by the next status
/// change: with busy agents the day used to stay empty.
@MainActor @Test func theHistoryCountsBeforeTheTurnsAreIn() async throws {
    let path = tmp().path + "/kelp-ovh-\(getpid()).sock"
    let server = try Unix.listen(path)
    defer {
        close(server)
        unlink(path)
    }
    let turnAsked = OSAllocatedUnfairLock(initialState: false)
    // A daemon that answers the history at once and never a turn.
    Thread.detachNewThread {   // until the app's client hangs up (the test's end)
        let fd = accept(server, nil, nil)
        defer { close(fd) }
        var lines = LineBuffer(), buf = [UInt8](repeating: 0, count: 65536)
        while case let n = read(fd, &buf, buf.count), n > 0 {
            for line in lines.append(Data(buf[0..<n])) {
                guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = m["id"] as? Int
                else { continue }
                guard m["method"] as? String == SessionHistory.name else {
                    turnAsked.withLock { $0 = true }
                    continue
                }
                _ = Unix.writeAll(fd, Data((#"{"jsonrpc":"2.0","id":\#(id),"result":[]}"# + "\n").utf8))
            }
        }
    }
    let (app, model) = madeUpDay()
    let client = try RPCClient(socket: path)
    defer { client.close() }
    app.daemon.use(client)
    #expect(!model.history.isEmpty)
    let read = Task { await model.load(since: model.since) }
    #expect(try await waitFor(30) { turnAsked.withLock { $0 } })   // a loaded machine is slow to connect
    read.cancel()
    await read.value
    #expect(model.history.isEmpty && model.failed == nil)   // this daemon has none
}

/// The page reads again when a chat's status changes, not when a terminal's or a plain command's does: those read
/// again cancelled every read before it was in.
@MainActor @Test(arguments: [(Session.shellAgent, false), (Session.customAgent, false), ("claude", true)])
func onlyAChatsStatusReadsThePageAgain(agent: String, readsAgain: Bool) {
    let (app, model) = madeUpDay()
    app.sessions.append(Session(id: "x", cwd: "/tmp/ov", command: agent, agent: agent, status: .idle))
    let before = model.stamp
    app.sessions[app.sessions.count - 1].status = .working
    #expect((model.stamp != before) == readsAgain)
}

/// With nothing to do the page says so in the middle of the stage, not pinned under its top.
@MainActor @Test func anEmptyStageSaysSoInItsMiddle() throws {
    let app = AppModel(builtins: [])
    let model = OverviewModel(app: app)
    let size = NSSize(width: 800, height: 600)
    let stage = Stage(
        app: app, model: model, place: OverviewPlace(), answers: OverviewAnswers(),
        desk: OverviewDesk([], app: app, since: model.today), costs: nil, wide: true)
    let view = NSHostingView(rootView: OverviewStage(stage: stage, need: nil).frame(width: 800, height: 600))
    view.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)   // never shown
    window.contentView = view
    var inked: [Int] = [], scale: CGFloat = 1
    let end = Date().addingTimeInterval(10)
    while inked.isEmpty, Date() < end {   // SwiftUI draws it once the run loop rests, later with other tests at work
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        scale = CGFloat(rep.pixelsHigh) / size.height
        let columns = Int(CGFloat(rep.pixelsWide) * 0.3)..<Int(CGFloat(rep.pixelsWide) * 0.7)
        inked = (0..<rep.pixelsHigh).filter { y in
            columns.contains { (rep.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.3 }
        }
    }
    let top = try #require(inked.first), bottom = try #require(inked.last)
    let middle = CGFloat(top + bottom) / 2 / scale
    #expect((size.height * 0.35...size.height * 0.6).contains(middle), "the empty state's middle is at \(middle)")
}

extension OneAtATime {
    /// An answer goes to its chat once, with the question it was for. A click as the stage changes answers nothing, and
    /// a chat that didn't take the answer can be answered again.
    @MainActor @Test func anAnswerGoesOnceAndNotAsTheStageChanges() async throws {
        let (app, model) = madeUpDay()
        let was = StripCard.choose
        defer { StripCard.choose = was }
        var given: [SessionChoose] = [], takes = true
        StripCard.choose = { _, choose in
            given.append(choose)
            return takes
        }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let answers = OverviewAnswers(), chat = try #require(model.app.session("s1"))
        func give(_ chat: Session, _ answer: String, now: Date) -> Bool {
            answers.act(.chat(chat), app: app, now: now) {
                await StripCard.choose(app, SessionChoose(id: chat.id, answer: answer, question: chat.summary))
            }
        }
        answers.moved = t0
        #expect(!give(chat, "allow", now: t0.addingTimeInterval(StripCard.arming / 2)))
        #expect(!answers.sent(.chat(chat)))
        let later = t0.addingTimeInterval(StripCard.arming * 2)
        #expect(give(chat, "allow", now: later) && !give(chat, "allow", now: later))
        #expect(answers.sent(.chat(chat)))
        #expect(try await waitFor(3) { given.count == 1 })
        #expect(answers.stands(later) && !answers.stands(t0))
        #expect(given.first?.id == "s1" && given.first?.answer == "allow" && given.first?.question == chat.summary)
        // The same words asked again are another question.
        var again = chat
        again.statusAt = Date()
        #expect(!answers.sent(.chat(again)))
        takes = false
        #expect(give(again, "deny", now: later))
        #expect(try await waitFor(3) { given.count == 2 && !answers.sent(.chat(again)) })
        // Once the question is gone its answer is forgotten: what comes back in the same words can be answered.
        answers.keep([.chat(chat)])
        #expect(answers.sent(.chat(chat)))
        answers.keep([.chat(again)])
        #expect(!answers.sent(.chat(chat)))
        // What was confirmed on a sheet counts, though another question came on the stage under it.
        #expect(answers.act(.chat(again), app: app, confirmed: true, now: t0) { true })
    }
}
