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
private func pr(_ state: String, failed: Int = 0) -> GitHub.PullRequest {
    .init(
        number: 7, title: "x", url: "", author: "", headRefName: "b", isDraft: false, state: state,
        checks: .init(failed: failed))
}

/// A card's column says where its work stands: a live, asking or limited agent is at work whatever its branch, then
/// the pull request decides, then whether its last turn's files are committed.
@Test(arguments: [
    (OverviewStage.Facts(status: .working, pr: pr("OPEN")), OverviewStage.working),
    (.init(status: .waiting, turnFiles: ["a"], dirty: ["a"]), .working),
    (.init(status: .done, limited: true, turnFiles: ["a"], dirty: ["a"]), .working),
    (.init(status: .done, turnFiles: ["a"], dirty: ["a"]), .review),
    (.init(status: .paused, turnFiles: ["a", "b"], dirty: ["b"]), .review),
    (.init(status: .done, turnFiles: ["a"], dirty: ["c"]), .done),
    (.init(status: .done), .working),
    (.init(status: .idle, pr: pr("OPEN"), turnFiles: ["a"], dirty: ["a"]), .pullRequest),
    (.init(status: .done, pr: pr("MERGED")), .done),
    (.init(status: .done, pr: pr("CLOSED"), turnFiles: ["a"], dirty: ["a"]), .review),
    (.init(status: .exited, turnFiles: ["a"], dirty: ["a"]), .done)
])
func aCardsStageFollowsItsWork(facts: OverviewStage.Facts, stage: OverviewStage) {
    #expect(OverviewStage.of(facts) == stage)
}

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

/// Needs Attention under the chats that need the user: each rule names its most pressing chat, and quiet rules say
/// nothing.
@Test func insightsFollowTheirRules() {
    func chat(_ id: String, _ status: AgentStatus, _ stage: OverviewStage, since: Double = 0) -> Insight.Chat {
        .init(id: id, title: id, status: status, stage: stage, since: at(since), folder: "f")
    }
    var asking = chat("ask", .waiting, .working, since: 10), older = chat("old", .waiting, .working, since: 5)
    asking.uncommitted = ["Sources/A.swift", "B.swift"]
    older.uncommitted = ["Sources/A.swift"]
    var review = chat("rev", .done, .review, since: -100)
    review.added = 3
    var full = chat("full", .working, .working)
    full.context = 0.9
    var broken = chat("ci", .idle, .pullRequest)
    broken.failedPR = 209
    let lines = Insight.of(
        [asking, older, review, full, broken], limit: .init(name: "5h", used: 0.85, resets: "3pm"), now: at(20))
    #expect(lines.map(\.kind) == [.checks, .sameFile, .review, .context, .limit])
    #expect(lines.first?.session == "ci")
    #expect(lines.first { $0.kind == .sameFile }?.title.contains("A.swift") == true)
    #expect(Insight.of([chat("calm", .done, .done)], limit: .init(name: "5h", used: 0.5, resets: nil)).isEmpty)
}

/// Each chat that needs the user has a line of its own with the sidebar's words: what it asks, or why it failed. The
/// ones that ask come first, each kind the oldest first, and a finished chat has none.
@Test func everyChatThatNeedsYouHasALine() {
    func chat(_ id: String, _ status: AgentStatus, _ says: String) -> Session {
        var session = Session(
            id: id, worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: status, createdAt: at(0),
            title: id, summary: says)
        session.statusAt = at(5)
        return session
    }
    let lines = Insight.needing([
        chat("build", .error, "npm run build failed"), chat("words", .waiting, "May I run npm install?"),
        chat("silent", .waiting, ""), chat("over", .done, "Done")
    ])
    #expect(lines.map(\.title) == ["words", "silent", "build"])
    #expect(lines.map(\.kind) == [.asks, .asks, .failed])
    #expect(lines.map(\.detail) == ["May I run npm install?", AgentStatus.waiting.words, "npm run build failed"])
    #expect(lines.allSatisfy { $0.since == at(5) } && Set(lines.map(\.id)).count == 3)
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

/// The board puts each chat where its work stands, an asking chat first in its column, and says what holds work up.
/// With KELP_SHOT set it writes pictures of today and of the week.
@MainActor @Test func theOverviewSortsADayOfChats() throws {
    let (app, model) = madeUpDay()
    let cards = model.cards
    func stage(_ title: String) -> OverviewStage? { cards.first { $0.session.displayTitle == title }?.stage }
    #expect(stage("Migrate orders to the new schema") == .working)
    #expect(stage("Translate the payment page") == .working)
    #expect(stage("Cursor pagination for /orders") == .review)
    #expect(stage("Docker image for staging") == .pullRequest)
    #expect(stage("Pagination in the admin") == .done)
    #expect(stage("Typos in the docs") == .done)
    #expect(cards.first?.session.status == .waiting)
    #expect(model.insights(cards).map(\.kind).prefix(3) == [.asks, .asks, .checks])

    guard let dir = ProcessInfo.processInfo.environment["KELP_SHOT"] else { return }
    for (name, week) in [("overview-today", false), ("overview-week", true)] {
        let view = NSHostingView(
            rootView: OverviewView(app: app, model: model, week: week).frame(width: 1500, height: 1250))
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
        try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
}

/// The stages keep inside the room they have: four side by side, or two columns in half a window. Four columns with a
/// least width ran out of the tab, under Needs Attention.
@MainActor @Test(arguments: [824, 845, 565] as [CGFloat])
func theStagesKeepInsideTheTab(width: CGFloat) {
    let (app, model) = madeUpDay()
    let cards = model.cards, hours = model.hours(cards)
    let board = NSHostingController(
        rootView: OverviewBoard(cards: cards, hours: hours, app: app, width: width) { _ in })
    let plate = NSHostingController(
        rootView: OverviewPlate(
            stats: (0..<6).map { .init(value: "1\($0) asking · 1 working", note: "") }, width: width))
    let room = NSSize(width: width, height: 5000)
    #expect(board.sizeThatFits(in: room).width <= width)
    #expect(plate.sizeThatFits(in: room).width <= width)
}

/// Needs Attention shows five lines and folds the rest, so a busy day doesn't push the page away.
@MainActor @Test func needsAttentionFoldsPastFiveLines() {
    let app = AppModel(builtins: [])
    func height(_ count: Int) -> CGFloat {
        let lines = (0..<count).map { Insight(kind: .asks, title: "t", detail: "d", session: "\($0)", since: t0) }
        return NSHostingView(rootView: InsightsColumn(insights: lines, app: app).frame(width: 260)).fittingSize.height
    }
    let line = height(5) - height(4)
    #expect(height(6) > height(5) && height(6) - height(5) < line)
    #expect(height(12) == height(6))
}

/// Under the pointer a card's actions take its figures' place: it is as tall as at rest, so nothing under it moves.
@MainActor @Test func aCardKeepsItsHeightUnderThePointer() {
    let (app, model) = madeUpDay()
    let cards = model.cards, hours = model.hours(cards)
    for card in cards {
        func height(hovered: Bool) -> CGFloat {
            NSHostingView(
                rootView: OverviewCardView(card: card, hours: hours, app: app, hovered: hovered) { _ in }
                    .frame(width: 300)
            ).fittingSize.height
        }
        #expect(height(hovered: true) == height(hovered: false), "\(card.session.displayTitle)")
    }
}

/// In a narrow column the words of a card's time row stay on one line, and its day's line gives way.
@MainActor @Test func aNarrowCardKeepsItsTimesOnOneLine() throws {
    let (app, model) = madeUpDay()
    let cards = model.cards.filter { $0.line.waitsNow != nil }, hours = model.hours(cards)
    #expect(!cards.isEmpty)
    for card in cards {
        func height(_ width: CGFloat) -> CGFloat {
            NSHostingView(
                rootView: OverviewCardView(card: card, hours: hours, app: app) { _ in }.frame(width: width)
            ).fittingSize.height
        }
        #expect(height(200) == height(400), "\(card.session.displayTitle)")
    }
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
/// kept. It used to show the cancellation as a failure and empty every card's last turn.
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
@MainActor @Test(arguments: [false, true])
func anEmptyPeriodIsCentredInThePage(week: Bool) throws {
    let app = AppModel(builtins: [])
    let model = OverviewModel(app: app)
    model.loaded = true
    let size = NSSize(width: 800, height: 600)
    let view = NSHostingView(rootView: OverviewView(app: app, model: model, week: week).frame(width: 800, height: 600))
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
