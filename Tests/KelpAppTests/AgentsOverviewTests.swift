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

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
/// A chat's day: worked while working, waited for the user between two turns unless away for hours, and waits now only
/// while it asks.
@Test func aDayLineReadsWorkAndWaits() {
    let line = DayLine.of(
        [
            .init(at: at(0), status: .idle), .init(at: at(10), status: .working), .init(at: at(40), status: .done),
            .init(at: at(50), status: .working), .init(at: at(60), status: .waiting),
            .init(at: at(65), status: .working),
            .init(at: at(70), status: .done), .init(at: at(300), status: .working), .init(at: at(310), status: .waiting)
        ], now: at(330))
    #expect(line.spans.map(\.kind) == [.worked, .waited, .worked, .waited, .worked, .worked, .waitsNow])
    #expect(line.turns == 4)
    #expect(line.worked == 55 * 60)
    #expect(line.waitsNow == TimeInterval(20 * 60))
    #expect(line.waited == (10 + 5 + 20) * 60)
    // Resting after the last turn isn't waiting: the user may never come back to it.
    let rested = DayLine.of([.init(at: at(0), status: .working), .init(at: at(5), status: .done)], now: at(60))
    #expect(rested.spans.map(\.kind) == [.worked])
}

/// The week counts each span on the day it began, and each chat once a day; the projects sum their chats.
@Test func theWeekSumsDaysAndProjects() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let lines = [
        "a": DayLine(spans: [
            .init(from: at(0), to: at(60), kind: .worked), .init(from: at(60), to: at(90), kind: .waited)
        ]),
        "b": DayLine(spans: [.init(from: at(-1440), to: at(-1400), kind: .worked)])
    ]
    let days = WeekSums.days(lines, days: 3, now: at(100), calendar: calendar)
    #expect(days.count == 3)
    #expect(days.last?.worked == 3600)
    #expect(days.last?.waited == 1800)
    #expect(days.last?.chats == 1)
    #expect(days[1].worked == 40 * 60)
    let projects = WeekSums.projects(lines) { $0 == "a" ? "shop" : "docs" }
    #expect(projects.map(\.name) == ["shop", "docs"])
    #expect(DayLine.longestWaits(lines, count: 1).first?.session == "a")
    #expect(DayLine.atOnce(Array(lines.values), from: at(0), to: at(120), step: 3600) == [1, 0])
}

/// The figures stand in one row while the widest fits its cell, else three in a row, then two; a figure is never cut.
@MainActor @Test func thePlatesFiguresWrapRatherThanBeCut() {
    let stats = ["2 asking · 1 working", "6m", "12m", "+0 −0", "0 PR · 0 merged", "42 %"].map {
        OverviewPlate.Stat(value: $0, note: "")
    }
    let widest = ("2 asking · 1 working" as NSString).size(
        withAttributes: [.font: NSFont.uiDigits(TextSize.title, weight: .semibold)]
    ).width
    for (width, columns) in [(1500, 6), (845, 3), (565, 2), (300, 1)] as [(CGFloat, Int)] {
        let found = OverviewPlate.columns(stats, width: width)
        #expect(found == columns, "\(width)")
        #expect(width / CGFloat(found) >= widest + 2 * Metrics.inset, "\(width)")
    }
    #expect(OverviewPlate.columns(Array(stats.prefix(2)), width: 1500) == 2)
}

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
    model.loaded = true
    model.dayStart = ago(600)
    return (app, model)
}

/// Each chat has one place: it asks or failed, it finished today, or it is at work. Kelp's own chat asks here only while
/// it isn't open beside the page, and a chat that only stood by finished nothing.
/// With KELP_SHOT set it writes pictures of the three pages.
@MainActor @Test func nowGivesEachChatOnePlace() throws {
    let (app, model) = madeUpDay()
    app.sessions.append(
        Session(
            id: "idle", worktreeId: "w0", cwd: "/", command: "claude", agent: "claude", status: .idle, title: "Stood by"
        ))
    var overview = Session(
        id: "ov", worktreeId: nil, cwd: "/", command: "claude", agent: "claude", status: .waiting, title: "Overview")
    (overview.role, overview.statusAt) = (.overview, Date())
    app.sessions.append(overview)
    func groups(beside: String? = nil) -> NowGroups {
        NowGroups(model.cards, needing: Session.needingYou(app), beside: beside)
    }
    let now = groups()
    // The longest wait first.
    #expect(now.needs.map(\.id) == ["s0", "s1", "ov"])
    #expect(now.working.map(\.id) == ["s2", "s3"])
    #expect(Set(now.finished.map(\.id)) == Set((4...10).map { "s\($0)" }))
    #expect(Set(now.sessions.map(\.id)).count == now.sessions.count)
    #expect(groups(beside: "ov").needs.map(\.id) == ["s0", "s1"])
    // Not looked at yet comes before the latest.
    let last = try #require(now.finished.last?.id)
    app.sessions[try #require(app.sessions.firstIndex { $0.id == last })].unread = true
    #expect(groups().finished.first?.id == last)
    // A failure needs the user too, with the questions.
    app.sessions[2].status = .error
    #expect(groups().needs.map(\.id).contains("s2") && !groups().working.map(\.id).contains("s2"))
    app.sessions[2].status = .working

    guard let dir = ProcessInfo.processInfo.environment["KELP_SHOT"] else { return }
    for (name, page) in [("now", OverviewView.Page.now), ("today", .today), ("week", .week)] {
        let view = NSHostingView(
            rootView: OverviewView(app: app, model: model, page: page).frame(width: 1500, height: 1250))
        view.frame = NSRect(x: 0, y: 0, width: 1500, height: 1250)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(
            named: ProcessInfo.processInfo.environment["KELP_SHOT_DARK"] == nil ? .aqua : .darkAqua)
        window.contentView = view
        view.wantsLayer = true
        window.appearance?.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        // The tab stands on the editor's card, which the picture's empty ground would leave black.
        let picture = NSImage(size: view.bounds.size)
        picture.lockFocus()
        window.appearance?.performAsCurrentDrawingAppearance {
            NSColor.textBackgroundColor.setFill()
            view.bounds.fill()
        }
        rep.draw(in: view.bounds)
        picture.unlockFocus()
        let png = picture.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(
            using: .png, properties: [:])
        try png?.write(to: URL(fileURLWithPath: "\(dir)/overview-\(name).png"))
    }
}

/// The page keeps inside the room it has, beside an open conversation too, and its plate with it.
@MainActor @Test(arguments: [824, 565, 300] as [CGFloat])
func thePageKeepsInsideTheTab(width: CGFloat) {
    let (app, model) = madeUpDay()
    let groups = NowGroups(model.cards, needing: Session.needingYou(app))
    let now = NSHostingController(rootView: OverviewNow(groups: groups, app: app, project: model.project(of:)))
    let plate = NSHostingController(
        rootView: OverviewPlate(
            stats: (0..<6).map { .init(value: "1\($0) asking · 1 working", note: "") }, width: width))
    let room = NSSize(width: width, height: 5000)
    #expect(now.sizeThatFits(in: room).width <= width)
    #expect(plate.sizeThatFits(in: room).width <= width)
}

/// More finished chats than fit fold behind a line that says how many, so what is at work stays in sight; one not
/// looked at yet is never folded away.
@MainActor @Test func finishedChatsFoldPastFive() {
    let (app, model) = madeUpDay()
    let made = model.cards[0]
    func height(_ count: Int, unread: Int = 0) -> CGFloat {
        let cards = (0..<count).map { i in
            var card = made
            card.session = Session(id: "f\(i)", cwd: "/", command: "claude", agent: "claude", status: .done, title: "t")
            card.session.unread = i < unread
            card.line = DayLine(spans: [], turns: 1)
            return card
        }
        let view = OverviewNow(groups: NowGroups(cards, needing: []), app: app, project: { _ in nil })
        return NSHostingView(rootView: view.frame(width: 600)).fittingSize.height
    }
    let row = height(5) - height(4)
    #expect(row > 0 && height(6) > height(5) && height(6) - height(5) < row)
    #expect(height(12) == height(6))
    #expect(height(12, unread: 7) == height(6) + 2 * row)
}

/// Today and 7 Days are read apart: switching drops what the other span read, so the page waits for its own history
/// rather than showing today's figures under the week's labels. A read again of the same span keeps what is shown.
@MainActor @Test func anotherSpanIsReadAnew() {
    let (_, model) = madeUpDay()
    let today = model.since
    model.begin(since: today)
    #expect(model.loaded && !model.history.isEmpty)
    model.begin(since: today.addingTimeInterval(-6 * 86400))
    #expect(!model.loaded && model.history.isEmpty)
}

/// A read cancelled by the next status change leaves the page as it was: no error, the turns and the loaded state
/// kept. It used to show the cancellation as a failure and empty every chat's last turn.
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
    model.loaded = false
    let turns = model.turns.mapValues(\.seconds)
    let read = Task { await model.load(since: model.since) }
    read.cancel()
    await read.value
    #expect(model.failed == nil && !model.loaded)
    #expect(model.turns.mapValues(\.seconds) == turns && !turns.isEmpty)
}

/// The page shows once the history is in, though the turns are still read and that read is cut short by the next
/// status change: with busy agents it used to stay on "Reading the history…".
@MainActor @Test func thePageShowsOnceTheHistoryIsIn() async throws {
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
    model.loaded = false
    let read = Task { await model.load(since: model.since) }
    #expect(try await waitFor(30) { turnAsked.withLock { $0 } })   // a loaded machine is slow to connect
    read.cancel()
    await read.value
    #expect(model.loaded && model.failed == nil)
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

/// The header counts the chats and their projects the way Artifacts counts its pages, and says nothing when there are
/// none, because the page says that itself.
@MainActor
@Test(arguments: [
    ([String](), ""),
    (["docs", "docs"], "2 chats · 1 projects"),   // the catalog's plurals ("1 project") aren't loaded in tests
    (["shop-api", "docs", "shop-api"], "3 chats · 2 projects")
])
func theOverviewsHeaderCountsChatsAndProjects(projects: [String], says: String) {
    #expect(OverviewView.facts(projects) == says)
}

/// A period with no chats says so in the middle of the page, as Artifacts, Tasks and History do, not pinned under the
/// header.
@MainActor @Test(arguments: OverviewView.Page.allCases)
func anEmptyPeriodIsCentredInThePage(page: OverviewView.Page) throws {
    let app = AppModel(builtins: [])
    let model = OverviewModel(app: app)
    model.loaded = true
    let size = NSSize(width: 800, height: 600)
    let view = NSHostingView(rootView: OverviewView(app: app, model: model, page: page).frame(width: 800, height: 600))
    view.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)   // never shown
    window.contentView = view
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    // The ink in the page's middle columns, under the header and its divider.
    let scale = CGFloat(rep.pixelsHigh) / size.height
    let columns = Int(CGFloat(rep.pixelsWide) * 0.3)..<Int(CGFloat(rep.pixelsWide) * 0.7)
    let inked = (Int(80 * scale)..<rep.pixelsHigh).filter { y in
        columns.contains { (rep.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.3 }
    }
    let top = try #require(inked.first), bottom = try #require(inked.last)
    let middle = CGFloat(top + bottom) / 2 / scale
    #expect((size.height * 0.35...size.height * 0.6).contains(middle), "the empty state's middle is at \(middle)")
}

/// Two chats of one folder with the same file changed and not committed are told apart from those that ended, or that
/// work elsewhere.
@MainActor @Test func aFileTwoChatsEditIsFound() {
    let (_, model) = madeUpDay()
    var a = model.cards[0], b = a
    (a.uncommitted, b.uncommitted) = (["A.swift", "B.swift"], ["B.swift"])
    #expect(OverviewModel.sharedFile([a, b]) == "B.swift")
    b.folder = "elsewhere"
    #expect(OverviewModel.sharedFile([a, b]) == nil)
    b.folder = a.folder
    b.session.status = .exited
    #expect(OverviewModel.sharedFile([a, b]) == nil)
}

extension OneAtATime {
    /// An answer on a row goes to its chat once, with the question it was for. A click as the rows change places answers
    /// nothing, and a chat that didn't take the answer can be answered again.
    @MainActor @Test func aRowsAnswerGoesOnceAndNotAsTheRowsMove() async throws {
        let (app, model) = madeUpDay()
        let was = StripCard.choose
        defer { StripCard.choose = was }
        var given: [SessionChoose] = [], takes = true
        StripCard.choose = { _, choose in
            given.append(choose)
            return takes
        }
        let answers = NowAnswers(), chat = try #require(model.app.session("s1"))
        answers.moved = t0
        answers.give(chat, "allow", app: app, now: t0.addingTimeInterval(StripCard.arming / 2))
        #expect(!answers.sent(chat))
        let later = t0.addingTimeInterval(StripCard.arming * 2)
        answers.give(chat, "allow", app: app, now: later)
        answers.give(chat, "allow", app: app, now: later)
        #expect(answers.sent(chat))
        #expect(try await waitFor(3) { given.count == 1 })
        #expect(given.first?.id == "s1" && given.first?.answer == "allow" && given.first?.question == chat.summary)
        // The same words asked again are another question.
        var again = chat
        again.statusAt = Date()
        #expect(!answers.sent(again))
        takes = false
        answers.give(again, "deny", app: app, now: later)
        #expect(try await waitFor(3) { given.count == 2 && !answers.sent(again) })
    }
}
