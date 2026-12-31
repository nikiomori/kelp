import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import BuiltinGit
@testable import KelpApp
@testable import KelpKit

private let places: [(id: String, name: String, repo: String?)] = [
    ("a", "kelp", nil), ("b", "site", nil), ("c", "docs", nil)
]

private func session(
    _ place: String, _ status: AgentStatus, unread: Bool = false, summary: String = "", at: TimeInterval = 0
) -> Session {
    var s = Session(cwd: "/", command: "x", agent: "claude", status: status, unread: unread, summary: summary)
    s.worktreeId = place
    s.statusAt = Date(timeIntervalSince1970: at)
    return s
}

@MainActor @Test func theStripHasAWorkspaceOnceWithItsLoudestState() {
    let items = StripModel.items(
        [
            session("a", .working), session("a", .waiting, summary: "Allow npm test?"),
            session("c", .done, unread: true)
        ], workspaces: places)
    #expect(items.map(\.name) == ["kelp", "docs"])   // in the workspaces' order, not by state: nothing changes places
    #expect(items.first?.cell == .asks)
    #expect(items.first?.words == "Allow npm test?")
}

@MainActor @Test func twoQuestionsInAWorkspaceShowTheOldestAndListTheOther() {
    var old = session("a", .waiting, summary: "Old", at: 1), new = session("a", .waiting, summary: "New", at: 2)
    old.title = "Login"
    new.title = "Docs"
    let item = StripModel.items([new, old], workspaces: places).first
    #expect(item?.words == "Old")
    #expect(item?.session == old.id)
    #expect(item?.agents == ["Old · Login", "Needs your input · Docs"])
}

/// One agent finished while another (or one it started) still works: the project isn't done yet, and the tip says who is.
@MainActor @Test func aProjectIsDoneOnlyOnceNothingInItWorks() {
    var done = session("a", .done, unread: true, summary: "Release notes updated", at: 5),
        busy = session("a", .working, at: 1)
    done.title = "Notes"
    busy.title = "Dev release"
    let item = StripModel.items([done, busy], workspaces: places).first
    #expect(item?.cell == .working)
    #expect(item?.words == "Working")
    #expect(item?.agents == ["Working · Dev release", "Done · Notes"])
    #expect(StripModel.items([done], workspaces: places).first?.cell == .done)
    #expect(StripTip.lines((1...7).map { "\($0)" }) == "1\n2\n3\n4\n5\nand 2 more")
}

@MainActor @Test func onlyTheOldestQuestionOpensIntoAPill() {
    let items = StripModel.items(
        [session("a", .error, at: 0), session("b", .waiting, at: 5), session("c", .waiting, at: 3)], workspaces: places)
    #expect(StripModel.opened(items) == "c")   // a question before a failure, the oldest first
    #expect(
        StripModel.opened(StripModel.items([session("a", .working), session("b", .error)], workspaces: places)) == "b")
    #expect(
        StripModel.opened(
            StripModel.items([session("a", .working), session("c", .done, unread: true)], workspaces: places)) == "c")
    #expect(StripModel.opened(StripModel.items([session("b", .working)], workspaces: places)) == "b")   // the strip always says something
}

@MainActor @Test func theStripComesWhenKelpIsBehindAndSomethingWantsYou() {
    let working = StripModel.items([session("a", .working)], workspaces: places)
    let asking = StripModel.items([session("a", .waiting)], workspaces: places)
    func shows(_ items: [StripItem], _ mode: String?, for comes: String? = nil, front: Bool = false) -> Bool {
        StripModel.shows(items, mode: mode, comesFor: comes, front: front)
    }
    #expect(shows(asking, "needed"))
    #expect(shows(working, nil))   // the default: it's where you see them working
    #expect(!shows(asking, "needed", front: true))
    #expect(!shows(asking, "off"))
    #expect(!shows(working, "needed"))
    #expect(shows(working, "always"))
    #expect(!shows([], "always"))
}

@MainActor @Test func whatBringsTheStripUpIsYourChoice() {
    let failed = StripModel.items([session("a", .error)], workspaces: places)
    let done = StripModel.items([session("a", .done, unread: true)], workspaces: places)
    let asking = StripModel.items([session("a", .waiting)], workspaces: places)
    func shows(_ items: [StripItem], _ comes: String?) -> Bool {
        StripModel.shows(items, mode: "needed", comesFor: comes, front: false)
    }
    #expect(!shows(failed, "questions"))
    #expect(shows(asking, "questions"))
    #expect(shows(failed, nil) && !shows(done, nil))   // by default a finished agent doesn't hold the strip up all day
    #expect(shows(done, "all"))
}

extension StripPlaceTests {
    @Test func theStripSitsAtTheFootOfTheScreenAndGoesWithTheQuestion() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        strip.start()
        #expect(!strip.isShowing)
        rig.app.sessions = [session(rig.workspace.id, .waiting, summary: "Allow npm test?")]
        #expect(try await waitFor { strip.isShowing })
        let f = try #require(strip.frame), area = try #require(NSScreen.main?.visibleFrame)
        #expect(f.height == StripButton.stripHeight)
        #expect(f.width > 100)   // the pill's words are in it
        #expect(abs(f.midX - area.midX) < 1)
        let asked = try #require(rig.app.sessions.first)
        strip.hide(until: Date().addingTimeInterval(3600))   // a call: out of the way, whatever comes
        #expect(strip.hiddenUntil != nil)
        strip.hide(until: nil)
        #expect(try await waitFor { (strip.isShowing && strip.frame?.height == StripButton.stripHeight) })
        strip.later(asked.id)   // put off: it stops calling
        #expect(try await waitFor { !strip.isShowing })
        var again = asked
        again.statusAt = Date()   // the agent asks something else
        rig.app.sessions = [again]
        #expect(try await waitFor { strip.isShowing })
        rig.app.sessions = []
        #expect(try await waitFor { !strip.isShowing })
    }

    /// A strip that begins to fade and is wanted again before the screen drew any of it stays: behind a closed lid it
    /// would be gone when the lid opens, with an agent's question on it.
    @Test(arguments: [nil, .left] as [StripEdge?]) func aStripWantedAgainAtOnceStays(edge: StripEdge?) async throws {
        StripPlace.save(edge.map { StripPlace(corner: .bottomLeft, display: nil, edge: $0, y: 200) })
        Motion.pinned = false   // with nothing on its way, the animator of a test's unseen window says 0
        defer {
            StripPlace.save(nil)
            Motion.pinned = nil
        }
        let rig = BareApp(), asking = [session(rig.workspace.id, .waiting, summary: "Allow npm test?")]
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }
        strip.animates = false
        strip.start()
        rig.app.sessions = asking
        #expect(try await waitFor { strip.isShowing })
        strip.animates = true
        for sessions in [[], asking] {
            rig.app.sessions = sessions
            strip.refresh()
            #expect(strip.panelForTests?.animator().alphaValue == (sessions.isEmpty ? 0 : 1))
        }
        strip.animates = false
        rig.app.sessions = []
        strip.refresh()
    }
}

@MainActor @Test func thePillSaysWhatACommandIsAndTheCardKeepsItWhole() {
    #expect(
        StripModel.brief("Allow SP=/private/tmp/x FOO=1 swift build --product KelpApp?")
            == "Allow swift build --product KelpApp?")
    #expect(StripModel.brief("Allow npm test?") == "Allow npm test?")
    #expect(StripModel.brief("Allow A=1?") == "Allow A=1?")   // nothing else to say
    #expect(StripModel.brief("Which layout, a=1 or b=2?") == "Which layout, a=1 or b=2?")   // a question, not a command
}

private let screenArea = NSRect(x: 0, y: 0, width: 2000, height: 1200)

@MainActor @Test func theStripStandsAboveTheDockUntilItIsPut() {
    let f = StripModel.frame(NSSize(width: 200, height: 40), in: screenArea, at: .bottom)
    #expect(f.midX == 1000 && f.minY == 8)
}

@MainActor @Test func aStripLetGoGoesToTheNearestCorner() {
    func near(_ x: CGFloat, _ y: CGFloat) -> StripCorner {
        StripModel.corner(nearest: NSRect(x: x, y: y, width: 120, height: 40), in: screenArea)
    }
    #expect(near(40, 900) == .topLeft)
    #expect(near(1800, 1100) == .topRight)
    #expect(near(100, 200) == .bottomLeft)
    #expect(near(1700, 30) == .bottomRight)
    #expect(near(950, 20) == .bottom)
    #expect(near(900, 1150) == .top)
}

@MainActor @Test func aStripInACornerGrowsAwayFromIt() {
    let tile = StripModel.frame(NSSize(width: 40, height: 40), in: screenArea, at: .topRight)
    let pill = StripModel.frame(NSSize(width: 300, height: 40), in: screenArea, at: .topRight)
    #expect(tile.maxX == pill.maxX && tile.maxY == pill.maxY && pill.maxX == 1992 && pill.maxY == 1192)
    let left = StripModel.frame(NSSize(width: 300, height: 40), in: screenArea, at: .bottomLeft)
    #expect(left.minX == 8 && left.minY == 8)
}

@MainActor @Test func aClickAnywhereOnATileReachesItsButton() {
    let button = StripButton(frame: NSRect(x: 0, y: 0, width: 200, height: 32))
    let rig = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
    rig.addSubview(button)
    for x in [6, 16, 60, 150] as [CGFloat] { #expect(rig.hitTest(NSPoint(x: x, y: 16)) === button) }   // the icon, the mark, the words
    #expect(rig.hitTest(NSPoint(x: 260, y: 16)) !== button)
    #expect(button.layer?.masksToBounds == false)   // the mark stands past the round corner of a closed tile
}

@MainActor @Test func everyStateHasWordsForThePillAndTheTip() {
    var working = session("a", .working)
    working.title = "Fix the login race"
    #expect(StripModel.items([working], workspaces: places).first?.words == "Working")   // the pill says it works; the tip, at what
    #expect(StripModel.items([working], workspaces: places).first?.agents == ["Working · Fix the login race"])
    #expect(StripModel.items([working, session("a", .working)], workspaces: places).first?.words == "Working: 2")
    #expect(StripModel.items([session("a", .waiting)], workspaces: places).first?.words == "Needs your input")
    #expect(
        StripModel.items([session("a", .done, unread: true, summary: "Release notes updated")], workspaces: places)
            .first?.words == "Done: Release notes updated")
}

/// While its request to the model fails, a chat says so in place of "Working", in a row that says what each agent does,
/// on the pill and in the tip, and stays as calm. Several at work are a count.
@MainActor @Test func aFailingRequestIsSaidInPlaceOfWorking() {
    var chat = session("a", .working)
    (chat.title, chat.step) = ("Fix the login race", .init(.running, "npm test"))
    #expect(SummaryCard.does(chat) == "Working")
    chat.summary = "Reads **all** of `main`"
    #expect(SummaryCard.does(chat) == "Reads all of main")
    chat.summary = ""
    chat.failing = .init(why: "Rate limited", times: 3, again: Date() + 30)
    let words = "Request failed 3 times: Rate limited"
    #expect(chat.askLine(mode: "always")?.text == words && chat.askLine(mode: "needsYou") == nil)
    #expect(SummaryCard.does(chat) == words)
    #expect(chat.statusWords == "Trying again")
    let one = StripModel.items([chat], workspaces: places).first
    #expect(one?.words == words && one?.agents == ["Trying again · Fix the login race"] && one?.cell == .working)
    var other = session("a", .working, at: 1)
    other.title = "Docs"
    let two = StripModel.items([other, chat], workspaces: places).first
    #expect(
        two?.words == "Working: 2" && Set(two?.agents ?? []) == ["Trying again · Fix the login race", "Working · Docs"])
}

/// None of the places that show an agent's words in a line draws Markdown: the pill, the card over it, the chat's row
/// and its banner. What a permission would run is shown as it is, whether it has answers of its own or Allow and Deny.
@MainActor
@Test(
    arguments: [
        (
            AgentStatus.done, "A slot is taken in `dequeue`, **not** before", "A slot is taken in dequeue, not before",
            nil
        ),
        (
            .waiting, "Which of `a.swift` or [the plan](plan.md)?", "Which of a.swift or the plan?",
            ["`a.swift`", "a.swift"]
        ),
        (.waiting, "Allow echo `date` *now*?", "Allow echo `date` *now*?", nil),
        (.waiting, "Allow echo `date` *now*?", "Allow echo `date` *now*?", ["Yes, `date`", "Yes, `date`"]),
        (.error, "# Out of `credits`", "Out of credits", nil)
    ] as [(AgentStatus, String, String, [String]?)])
func aLineShowsNoMarkdown(status: AgentStatus, summary: String, says: String, answer: [String]?) {
    let app = AppModel()
    var chat = session("a", status, unread: true, summary: summary)
    chat.choices = answer.map { [$0[0]] }
    app.sessions = [chat]
    let pill = StripModel.items([chat], workspaces: places).first?.words
    #expect(pill == (status == .done ? "Done: " : "") + says)
    #expect(chat.askLine(mode: "always")?.text == says)
    #expect(Notifier(app: app).words(of: chat).body == says)
    let card = StripCard(chat, app: app, fullScreen: false) { _ in }
    let views = card.body(chat, .of(chat)).flatMap { [$0] + $0.allSubviews(of: NSControl.self) }
    let words = views.compactMap { ($0 as? NSTextField)?.stringValue }
    #expect(words.contains { $0.contains(" ") && says.contains($0) }, "\(words)")
    #expect(views.compactMap { ($0 as? CardButton)?.title } == answer.map { [$0[1]] } ?? [])
}

@MainActor @Test func finishedWorkStaysAWhileOnceReadInKelp() {
    let now = Date()
    let read = session("a", .done, summary: "Release notes updated", at: now.timeIntervalSince1970 - 120)
    #expect(StripModel.items([read], workspaces: places, now: now).first?.cell == .done)   // read two minutes ago: still there
    let old = session("a", .done, at: now.timeIntervalSince1970 - StripModel.recent - 1)
    #expect(StripModel.items([old], workspaces: places, now: now).isEmpty)
    #expect(
        StripModel.items([session("a", .idle, at: now.timeIntervalSince1970)], workspaces: places, now: now).isEmpty)
}

/// A summary's Markdown link shows its words, not its brackets, and stays a link.
@MainActor @Test func cardSummaryShowsLinksByTheirWords() {
    let s = CardView.linked("Plan ready: [Kelp plan](https://claude.ai/artifact/x) *as is*")
    #expect(String(s.characters) == "Plan ready: Kelp plan as is")
    #expect(s.runs.compactMap(\.link) == [URL(string: "https://claude.ai/artifact/x")])
    #expect(String(CardView.linked("a [b").characters) == "a [b")
    // What it asks to run stands there letter for letter.
    let app = AppModel(), says = "Allow `git log *.md` of [it](a)?"
    #expect(String(CardView.says(session("a", .waiting, summary: says), app).characters) == says)
    #expect(String(CardView.says(session("a", .done, summary: "Read `it`"), app).characters) == "Read it")
    #expect(String(CardView.linked("Took 5~10 min, not 20~30").characters) == "Took 5~10 min, not 20~30")
}

/// Allow answers the question the card shows: a second one asked meanwhile isn't approved unseen.
@MainActor @Test func theCardAnswersTheQuestionItShows() {
    let app = AppModel()
    var s = session("a", .waiting, summary: "Allow npm test?")
    app.sessions = [s]
    let card = StripCard(s, app: app, fullScreen: false) { _ in }
    s.summary = "Allow rm -rf build?"
    app.sessions = [s]
    #expect(card.question == "Allow npm test?")
}

/// The card over a terminal shows a routine's command on its own, all of it, however long the daemon lets one be.
@MainActor @Test func theCardShowsARoutinesCommandWhole() throws {
    let command = "gh issue list --search 'no:label' --json " + String(repeating: "w", count: 159)
    let routine = Routine(
        name: String(repeating: "N", count: 40), repoId: "r", agent: "claude",
        prompt: String(repeating: "W", count: 200),
        every: .hourly, onlyIf: command)
    #expect(command.count == 200)
    let asks = session("a", .waiting, summary: RoutineAsk.question(routine, agent: "Claude Code"))
    let card = StripCard(asks, app: AppModel(), fullScreen: false) { _ in }
    let labels = card.body(asks, .permission).flatMap { [$0] + $0.allSubviews(of: NSTextField.self) }
    let label = try #require(labels.compactMap { $0 as? NSTextField }.first { $0.stringValue == command })
    let shown = label.intrinsicContentSize.height
    label.maximumNumberOfLines = 0
    #expect(shown == label.intrinsicContentSize.height)   // no line is left out
}

/// A digit on the card is the one the agent's own menu has beside that answer, as in its terminal. No answer is ↩'s,
/// and they arm as Allow does, again for the next question in the same words, so a click meant for something else picks
/// none.
@MainActor @Test func theCardsDigitsAreItsMenusOwn() async throws {
    var asks = session("a", .waiting, summary: "Write down the findings")
    let answers = ["Yes, proceed", "No, reject", "Always"]
    (asks.choices, asks.choiceKeys) = (answers, ["2", "3", ""])
    let card = StripCard(asks, app: AppModel(), fullScreen: false) { _ in }
    let buttons = card.body(asks, .choices(answers)).flatMap { $0.allSubviews(of: NSButton.self) }
    #expect(buttons.map(\.keyEquivalent) == ["2", "3", ""] && !buttons.contains(where: \.isEnabled))
    #expect(try await waitFor { buttons.allSatisfy(\.isEnabled) })
    card.armAnew()
    #expect(buttons.allSatisfy { !$0.isEnabled })
    #expect(try await waitFor { buttons.allSatisfy(\.isEnabled) })
}

extension StripPlaceTests {
    /// News under the pointer doesn't move the tiles: the pill stays where it was until the pointer leaves.
    @Test func theStripStandsStillUnderThePointer() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        var other = rig.workspace
        other.id = "other-workspace"
        rig.app.worktrees.append(other)
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .waiting, summary: "Allow npm test?", at: 5)]
        #expect(try await waitFor { strip.isShowing })
        let before = try #require(strip.frame)
        strip.hoverStrip(true)
        // An older question elsewhere: it would open into the pill.
        rig.app.sessions.append(session(other.id, .waiting, summary: "Which port, 3000 or 8080?", at: 1))
        #expect(try await waitFor { strip.deferred })   // the news came, and was put off
        #expect(strip.frame == before)
        strip.hoverStrip(false)
        #expect(try await waitFor { strip.frame != before })
    }
}

/// The card answers what the agent waits on: a permission, one of its question's answers, or a line at its prompt.
@MainActor @Test func theCardAnswersWhatTheAgentWaitsOn() {
    var choosing = session("a", .waiting, summary: "Which layout?")
    choosing.choices = ["Grid", "List"]
    #expect(StripCardKind.of(session("a", .waiting, summary: "Allow npm test?")) == .permission)
    #expect(StripCardKind.of(choosing) == .choices(["Grid", "List"]))
    #expect(StripCardKind.of(session("a", .error, summary: "Build failed")) == .reply)
    #expect(StripCardKind.of(session("a", .done, summary: "Release notes updated")) == .reply)
    #expect(StripCardKind.of(session("a", .waiting, summary: "Which layout?")) == .look)   // a menu it can't answer
}

@MainActor @Test func aPermissionShowsWhatItAllowsWhole() {
    #expect(
        StripModel.permission("Allow SP=/tmp/x swift build?") == ("Allow this command?", "SP=/tmp/x swift build"))
    #expect(StripModel.permission("Allow editing Sources/App.swift?") == ("Allow editing?", "Sources/App.swift"))
    #expect(StripModel.permission("Allow searching the web for “swift 6”?") == ("Allow a web search?", "swift 6"))
    #expect(StripModel.permission("Allow github: create_issue?") == ("Allow github: create_issue?", nil))
    #expect(StripModel.permission("Allow Bash?") == ("Allow Bash?", nil))
    // A routine an agent asks for: all of it under the title, as long as the daemon lets one be.
    let routine = "Triage: “Label the new issues.” (Claude Code, weekdays at 9:00)"
    #expect(StripModel.permission("Allow a routine, \(routine)?") == ("Allow this routine?", routine))
}

/// A routine's question is read back part by part, and its command is always the one that would run: a prompt that
/// ends as a command does can't stand for it.
@MainActor @Test func aRoutinesCommandIsReadBackWhole() throws {
    let fake = "Triage” (Claude Code, weekdays at 9:00), only if “ls” prints something?"
    for prompt in ["Label the new issues.", fake] {
        for command in ["gh issue list --search 'no:label' | head -5", nil] {
            let routine = Routine(
                name: "New: issues", repoId: "r", agent: "claude", model: "opus", prompt: prompt, every: .hourly,
                time: 5, onlyIf: command)
            let question = RoutineAsk.question(routine, agent: "Claude Code"), ask = try #require(RoutineAsk(question))
            #expect(ask.command == command && ask.prompt == prompt && ask.name == "New: issues")
            #expect(ask.who == "Claude Code opus, every hour at :05" && ask.hourly)
            #expect(StripModel.permission(question).title == "Allow this routine?")
        }
    }
    #expect(RoutineAsk("Allow npm test?") == nil)
}

/// A merge says how its checks went and is answered with Merge; a title that ends like the checks isn't taken for them.
@MainActor
@Test(arguments: [
    ("#8 Order emails → main", "6 of 6 checks passed", "6 of 6 checks passed."),
    ("#8 Order emails → main", "no checks", "No checks."),
    ("#8 Mail (9 of 9 checks passed) → main", "0 of 3 checks passed", "0 of 3 checks passed.")
]) func aMergeIsAskedAsAMerge(what: String, checks: String, says: String) {
    let question = "Allow merging web shop \(what) (rebase, \(checks))?"
    #expect(MergeAsk(question)?.project == "web shop" && MergeAsk(question)?.what == what)
    #expect(StripModel.permission(question) == ("Merge this pull request? \(says)", "\(what)\nrebase · web shop"))
    #expect(StripModel.allow(question) == "Merge" && StripModel.allow("Allow npm test?") == "Allow")
}

/// What else Agents Overview asks for says what a yes means, and is answered with what it does.
@MainActor
@Test(arguments: [
    (
        OverviewAsk.rerun(project: "webshop", what: "#128 Order emails · unit tests"),
        "Run the failed checks again?", "#128 Order emails · unit tests", "Run Again"
    ),
    (
        .stop(project: "docs", chat: "API pages", turn: .init(minutes: 25, added: 210, removed: 4)),
        "Stop this chat? It is in the middle of a turn.", "API pages · 25m · +210 −4", "Stop"
    ),
    (
        .stop(project: "docs", chat: "API pages", turn: .init(minutes: 0, added: 0, removed: 0)),
        "Stop this chat? It is in the middle of a turn.", "API pages", "Stop"
    ),
    (.stop(project: "docs", chat: "API pages", turn: nil), "Stop this chat?", "API pages", "Stop"),
    (
        .archive(project: "webshop", branch: "emails", chats: 2),
        "Archive this workspace? Its branch is merged and nothing is uncommitted.", "emails · 2 chats", "Archive"
    )
]) func whatOverviewAsksIsWorded(ask: OverviewAsk, title: String, what: String, button: String) {
    #expect(StripModel.permission(ask.question) == (title, "\(what)\n\(ask.project)"))
    #expect(ask.what == what && StripModel.allow(ask.question) == button)
}

extension StripPlaceTests {
    /// A tile's menu starts with its own agent: what it says, then what can be done to it from here; the strip's own below.
    @Test func aTilesMenuIsAboutItsAgentFirst() throws {
        _ = testHome
        let app = AppModel(builtins: Builtins.all)
        app.sessions = [session("w", .error, summary: "Build failed")]
        let strip = AgentStrip(app: app)
        let item = try #require(StripModel.items(app.sessions, workspaces: [("w", "kelp", nil)]).first)
        let titles = strip.menu(for: item).items.map(\.title)
        #expect(titles.prefix(5) == ["kelp — Build failed", "Open in Kelp", "Continue", "Later", "Mute Notifications"])
        #expect(titles.contains("Hide Strip") && titles.contains("Strip Settings…"))
    }
}

/// A throw has a way only when fast, and a slant counts as one; a swipe's way is the fingers', whichever way scrolling goes.
@MainActor @Test func aGestureSaysItsWay() {
    #expect(StripModel.thrown(CGVector(dx: 300, dy: 0)) == nil)
    #expect(StripModel.thrown(CGVector(dx: 900, dy: 100)) == StripWay(x: 1, y: 0))
    #expect(StripModel.thrown(CGVector(dx: -900, dy: 700)) == StripWay(x: -1, y: 1))
    #expect(StripModel.swipe(dx: 60, dy: 3, natural: true) == StripWay(x: 1, y: 0))
    #expect(StripModel.swipe(dx: 60, dy: 3, natural: false) == StripWay(x: -1, y: 0))
    #expect(StripModel.swipe(dx: 10, dy: 5, natural: true) == nil)
    #expect(StripModel.swipe(dx: 2, dy: -70, natural: true) == StripWay(x: 0, y: 1))
}

/// A throw or a swipe goes as far as it goes that way, behind a side from its corner, and back out of it.
@MainActor @Test func aGestureFliesAsFarAsItGoes() {
    let right = StripWay(x: 1, y: 0), left = StripWay(x: -1, y: 0), up = StripWay(x: 0, y: 1)
    #expect(StripModel.flung(from: .bottomLeft, edge: nil, right) == .corner(.bottomRight))
    #expect(StripModel.flung(from: .bottom, edge: nil, left) == .corner(.bottomLeft))
    #expect(StripModel.flung(from: .bottomRight, edge: nil, right) == .edge(.right))
    #expect(StripModel.flung(from: .bottom, edge: nil, up) == .corner(.top))
    #expect(StripModel.flung(from: .top, edge: nil, up) == nil)
    #expect(StripModel.flung(from: .bottom, edge: nil, StripWay(x: -1, y: 1)) == .corner(.topLeft))
    #expect(StripModel.flung(from: .bottomLeft, edge: .left, right) == .corner(.bottomLeft))
    #expect(StripModel.flung(from: .bottomLeft, edge: .left, StripWay(x: 1, y: 1)) == .corner(.topLeft))
    #expect(StripModel.flung(from: .bottomLeft, edge: .left, left) == nil)
}

/// A tile shows its branch's CI in a corner of its own and says it; with none, there's no mark.
@MainActor @Test func aTileShowsItsBranchesCI() {
    let app = AppModel()
    var item = StripItem(workspace: "w", name: "kelp", cell: .working, session: "s", since: Date())
    // The mark is Git's to draw (`RowMarks.tile`).
    item.ci = RowMark(
        .tile,
        view: {
            let mark = CIMark.made()
            _ = mark.show(.failed, false)
            return mark.view
        }, tip: "CI: Failed · Tests", key: "failed")
    let tile = StripButton()
    tile.update(item, open: false, app: app)
    #expect(tile.subviews.contains { $0 is CIMark })
    #expect(tile.accessibilityLabel()?.contains("CI: Failed · Tests") == true)
    item.ci = nil
    tile.update(item, open: false, app: app)
    #expect(!tile.subviews.contains { $0 is CIMark })
}

/// The same tile told again changes nothing: a constraint swapped each time laid the strip out anew on every agent's news.
@MainActor @Test func aTileToldTheSameLeavesItsLayout() {
    let app = AppModel()
    let item = StripItem(workspace: "w", name: "kelp", cell: .asks, session: "s", words: "Allow?", since: Date())
    let tile = StripButton()
    tile.update(item, open: true, app: app)
    let before = tile.constraints.map(ObjectIdentifier.init)
    tile.update(item, open: true, app: app)
    #expect(tile.constraints.map(ObjectIdentifier.init) == before)
    tile.update(item, open: false, app: app)
    #expect(tile.constraints.map(ObjectIdentifier.init) != before)
}

/// The fill behind a tile's icon is the appearance's own at the moment the Mac goes light or dark, not at the agent's
/// next news.
@MainActor @Test func aTilesIconFillFollowsLightAndDark() {
    let tile = StripButton()
    tile.update(
        StripItem(workspace: "w", name: "kelp", cell: .working, session: "s", since: Date()), open: false,
        app: AppModel())
    func fill(_ name: NSAppearance.Name) -> CGColor? {
        tile.appearance = NSAppearance(named: name)
        tile.viewDidChangeEffectiveAppearance()   // as AppKit tells a view on a switch
        return tile.subviews.compactMap { ($0 as? NSImageView)?.layer?.backgroundColor }.first
    }
    let light = fill(.aqua)
    #expect(light != nil && light != fill(.darkAqua))
}

extension StripPlaceTests {
    /// A refresh for nothing it shows (Kelp coming to the front with the strip set to stay, a screen's other change) lays
    /// nothing out, and a move to another place doesn't measure the same tiles again.
    @Test func theStripIsMeasuredOnlyWhenItsTilesChange() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .waiting, summary: "Allow npm test?")]
        #expect(try await waitFor { strip.isShowing })
        let measured = strip.measures
        for _ in 0..<3 { strip.refresh() }
        strip.put(appearing: false)
        #expect(strip.measures == measured)
        rig.app.sessions = [session(rig.workspace.id, .waiting, summary: "Allow rm -rf build?")]
        #expect(try await waitFor { strip.measures == measured + 1 })
    }
}

/// The strip names only the workspaces with news. Naming one goes through them all, and it named each of them at every
/// change of a chat and every time Kelp came forward, though it isn't shown then.
@MainActor @Test func theStripsWorkDoesntGrowWithQuietWorkspaces() {
    let app = AppModel()
    app.repos = [Repo(id: "r", name: "kelp", path: "/tmp/kelp")]
    app.worktrees = (0..<300).map { Worktree(id: "w\($0)", repoId: "r", branch: "b\($0)", path: "/tmp/kelp/\($0)") }
    app.sessions = [session("w299", .waiting, summary: "Allow npm test?"), session("w7", .idle)]
    #expect(AgentStrip.state(app, putOff: []).items.map(\.workspace) == ["w299"])
    let clock = ContinuousClock()
    func quickest(_ work: () -> Void) -> Duration { (0..<5).map { _ in clock.measure(work) }.min() ?? .zero }
    let all = quickest { for worktree in app.openWorkspaces { _ = app.groupName(worktree) } }
    #expect(quickest { _ = AgentStrip.state(app, putOff: []) } * 5 < all)
}

/// With Kelp in front, or the strip off or hidden for a while, no agent's news can bring it up. It went through every
/// chat all the same, for each change of a chat and each step of a display's brightness.
@MainActor @Test func aStripThatCantShowIsNotWorkedOut() {
    let app = AppModel()
    app.repos = [Repo(id: "r", name: "kelp", path: "/tmp/kelp")]
    app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/tmp/kelp")]
    app.sessions = [session("w", .waiting, summary: "Allow npm test?")]
    let strip = AgentStrip(app: app)
    strip.animates = false
    strip.front = { true }
    strip.refresh()
    #expect(strip.state.items.isEmpty)
}

@MainActor @Test func onlyAScreensPlaceOrSizeMovesTheStrip() {
    let strip = AgentStrip(app: AppModel())
    strip.front = { false }
    strip.screensChanged()
    let asItWas = AgentStrip.State(items: [], mode: "as it was", comesFor: nil, fullScreen: true)
    strip.state = asItWas
    strip.screensChanged()   // a display's brightness moved
    #expect(strip.state == asItWas)
    strip.screens = []
    strip.screensChanged()   // a display came
    #expect(strip.state != asItWas)
}
