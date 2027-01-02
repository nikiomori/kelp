import Agents
import AppKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinActivity
@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@testable import BuiltinRoutines
@testable import BuiltinRun
@testable import Core
@testable import CoreUsage
@testable import DesignKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private func session(_ status: AgentStatus, unread: Bool = false, agent: String? = "claude", summary: String = "")
    -> Session
{
    Session(cwd: "/", command: "x", agent: agent, status: status, unread: unread, summary: summary)
}

@MainActor @Test func quickOpenRanksPrefixThenWordThenContainsThenSeveralWords() {
    let ranked = [
        QuickOpen.wordScore("Open Settings", "open"),
        QuickOpen.wordScore("Open Settings", "sett"),   // starts a word
        QuickOpen.wordScore("Open Settings", "ttings"),   // somewhere inside
        QuickOpen.wordScore("Open Recent Project", "pro rec")   // every word starts a word, in any order
    ].map { $0 ?? -1 }
    #expect(zip(ranked, ranked.dropFirst()).allSatisfy { $0 > $1 } && ranked.last ?? 0 > 0, "\(ranked)")
    #expect(QuickOpen.wordScore("Open Settings", "xyz") == nil)
    #expect(QuickOpen.wordScore("Anything", "  ") == 0)   // an empty query matches everything equally
    #expect(QuickOpen.wordScore("OPEN", "open") == QuickOpen.wordScore("open", "open"))   // case doesn't matter
}

/// A layout change still waiting out the save's pause is saved when the app quits, not lost with it.
@MainActor @Test func aLayoutChangedJustBeforeQuittingIsSaved() {
    let id = "quit-\(UUID().uuidString.prefix(6))", key = "layout/\(id)"
    let app = AppModel(builtins: Builtins.tested)
    let area = EditorArea(app: app, workspaceId: id)
    area.layout.add("file:///tmp/quit.txt")
    #expect(app.uiState[key] == nil)   // waiting
    app.workbench.layouts.save()
    #expect(app.uiState[key] != nil)
}

/// Scored off the main thread: files by fuzzy path, the rest by title words (a command a little ahead), unmatched left out.
@Test func quickOpenScoresAQueryOffTheMainThread() async {
    let items = [
        QuickOpen.Match(title: "Color Theme", command: false),
        QuickOpen.Match(title: "Open Settings", command: true),
        QuickOpen.Match(title: "Settings: Font", command: false)
    ]
    let files = [ProjectFiles.FuzzyPath("Sources/Settings/SettingsWindow.swift")]
    let best = await Task.detached { QuickOpen.best(items, "sett", files: files) }.value
    #expect(best == [3, 2, 1])
}

/// A peeking panel stays while the pointer crosses from the window's edge strip (4 pt) to the panel (6 pt in), and on
/// either side; it goes once the pointer is past the panel.
@MainActor @Test func aPeekingPanelStaysWhileThePointerCrossesTheGapFromTheEdge() {
    let edge = NSRect(x: 0, y: 0, width: 4, height: 800), panel = NSRect(x: 6, y: 6, width: 260, height: 788)
    #expect(MainWindowController.overPeek(NSPoint(x: 5, y: 400), panel: panel, edge: edge))   // the gap
    #expect(MainWindowController.overPeek(NSPoint(x: 2, y: 400), panel: panel, edge: edge))
    #expect(MainWindowController.overPeek(NSPoint(x: 100, y: 400), panel: panel, edge: edge))
    #expect(!MainWindowController.overPeek(NSPoint(x: 300, y: 400), panel: panel, edge: edge))
    // A card the panel opened beside it (here to its right, as from a right-hand inspector it is to the left), and the
    // step to it, keep the panel.
    let card = NSRect(x: 276, y: 300, width: 320, height: 200)
    #expect(MainWindowController.overPeek(NSPoint(x: 270, y: 400), panel: panel, edge: edge, cards: [card]))
    #expect(MainWindowController.overPeek(NSPoint(x: 400, y: 400), panel: panel, edge: edge, cards: [card]))
    #expect(!MainWindowController.overPeek(NSPoint(x: 400, y: 100), panel: panel, edge: edge, cards: [card]))
}

/// The pointer passing over the window's edge brings no panel; resting there `Motion.edgeRest` does, as in Arc. A
/// second edge entered after the first was left fires after the first would have, on the same queue.
@MainActor @Test func aHiddenPanelComesOnlyWhenThePointerRestsAtTheEdge() async throws {
    let passed = EdgeTrigger(), rested = EdgeTrigger()
    var came = (passed: 0, rested: 0)
    passed.onEnter = { came.passed += 1 }
    rested.onEnter = { came.rested += 1 }
    let event = try #require(
        NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
    passed.mouseEntered(with: event)
    passed.mouseExited(with: event)
    rested.mouseEntered(with: event)
    #expect(came.rested == 0)   // not at once
    try await waitFor { came.rested == 1 }
    #expect(came.passed == 0)
}

/// The context ring: nothing while there's room, then grey, orange, red — by share in a 200k window, by tokens in 1M.
@MainActor @Test func theContextRingColoursAtTheTokensWhereAnswersSlip() {
    func level(_ used: Int, _ window: Int) -> Int {
        ContextMeter.level(SessionContextWindow.Usage(used: used, window: window))
    }
    #expect([99_000, 100_000, 130_000, 150_000].map { level($0, 200_000) } == [0, 1, 2, 3])
    #expect([199_000, 200_000, 400_000, 600_000].map { level($0, 1_000_000) } == [0, 1, 2, 3])
    #expect(ContextMeter.level(nil) == 0 && level(5, 0) == 0)
}

/// ">" first in ⌘P turns it into ⇧⌘P, its "Commands ›" token in the field; ⌫ past the start goes back, as in VS Code.
@MainActor @Test func aGreaterThanSignTurnsOpenQuicklyIntoCommandsAndBackspaceTurnsItBack() {
    _ = testHome
    _ = NSApplication.shared
    let q = QuickOpen(app: AppModel(builtins: Builtins.tested))
    q.build()
    q.field.stringValue = ">new"
    q.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(q.commandsOnly && q.field.stringValue == "new" && q.field.scope == "Commands")
    q.field.stringValue = ""
    #expect(q.control(q.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.deleteBackward(_:))))
    #expect(!q.commandsOnly && q.field.scope == nil)
}

/// VoiceOver hears that a banner is an error, which the eye reads off its red sign. A plain message is said as it is,
/// after the name it leads with.
@MainActor @Test func anErrorBannerIsSpokenAsOne() {
    #expect(Banner.spoken("Couldn't push.", title: nil, style: .error) == "Error. Couldn't push.")
    #expect(Banner.spoken("Copied.", title: "Kelp", style: .info) == "Kelp. Copied.")
}

/// ⌘P's tabs say where they are in words: a file inside its workspace, a page's host, the changes; never their address.
@MainActor @Test func paletteTabsSayWhereTheyAre() {
    #expect(QuickOpen.place(TabURI.file("/w/Sources/App.swift"), root: "/w").detail == "Sources/App.swift")
    #expect(QuickOpen.place(TabURI.file(NSHomeDirectory() + "/notes.md"), root: "/w").detail == "~/notes.md")
    #expect(QuickOpen.place(TabURI.diff("w1"), root: "/w").detail == "Changes")
    #expect(QuickOpen.place("https://example.com/a/b", root: nil).detail == "example.com")
}

extension OneAtATime {
    /// ⇧⌘P's empty list starts with what was run from it last, newest first; one the menus no longer offer drops out.
    @Test func commandsRunFromThePaletteComeBackFirst() {
        let saved = UserDefaults.standard.stringArray(forKey: QuickOpen.usedKey)
        defer { UserDefaults.standard.set(saved, forKey: QuickOpen.usedKey) }
        UserDefaults.standard.removeObject(forKey: QuickOpen.usedKey)
        func item(_ title: String, _ kind: String = "Command") -> QuickOpen.Item {
            QuickOpen.Item(kind: kind, icon: "", title: title, detail: "File", action: {})
        }
        let pool = [
            item("New Workspace"), item("Close Tab"), item("Appearance: Color Theme", "Setting"), item("Reload")
        ]
        for t in ["Close Tab", "New Workspace", "Close Tab"] { QuickOpen.remember(item(t)) }
        QuickOpen.remember(item("Appearance: Color Theme", "Setting"))
        QuickOpen.remember(item("Open Quickly", "File"))   // not a command: not kept
        QuickOpen.remember(item("Gone"))
        let used = QuickOpen.recentlyUsed(pool)
        #expect(used.map(\.title) == ["Appearance: Color Theme", "Close Tab", "New Workspace"])
        #expect(used.allSatisfy { $0.recent })
    }
}

/// A notification's headline is the reply's first sentence, without "I", Markdown or the end's full stop; a dot in a
/// file or version name doesn't end it.
@MainActor @Test func notificationsReadTheFirstSentenceAsAHeadline() {
    let cases = [
        ("I added `mul(a, b)` to `calc.py`. It returns the product.", "Added mul(a, b) to calc.py"),
        ("I've fixed the login bug!\nMore detail below.", "Fixed the login bug!"), ("Done", "Done"),
        ("В Sources **356 файлов**, считая подпапки.", "В Sources 356 файлов, считая подпапки"),
        ("Updated README.md and docs/arch.md. Tests pass.", "Updated README.md and docs/arch.md"),
        ("Is v1.2 ready? Yes.", "Is v1.2 ready?"), ("Fixed it.", "Fixed it"),
        ("## Result\n\nAll of it passes.", "Result"), ("See [the plan](docs/plan.md). It is short.", "See the plan"),
        ("I read `**/*.swift`, all of it.", "Read **/*.swift, all of it"), ("```\nmake test\n```", "make test")
    ]
    for (reply, headline) in cases { #expect(Notifier.firstSentence(reply) == headline) }
    let long = String(repeating: "word ", count: 40)
    let cut = Notifier.firstSentence(long)
    #expect(cut.count == 90 && cut.hasSuffix("…"))   // long text is cut to fit a banner
}

@MainActor @Test func onlyAWaitingAgentAsksForPermission() {
    #expect(session(.waiting, summary: "Claude needs your permission to use Bash").asksPermission)
    #expect(session(.waiting, summary: "Allow rm -rf build?").asksPermission)
    #expect(!session(.working, summary: "needs your permission").asksPermission)   // not waiting any more
    #expect(!session(.waiting, summary: "Which file should I edit?").asksPermission)
    var elsewhere = session(.waiting, summary: "Codex asks: touch allow.txt")
    elsewhere.questionId = ""   // only its terminal takes an answer
    #expect(!elsewhere.asksPermission && !elsewhere.asksInWords)
    // A question of the agent's own may speak of permissions, and Kelp may ask for its own while it is open.
    for words in ["Allow guests to upload?", String(repeating: "Which permissions? ", count: 9)] {
        var s = session(.waiting, summary: "")
        s.questions = [SessionQuestion(question: words + "\nPick one.", options: [])]
        s.summary = Hooks.permissionAsk(
            .object([
                "tool_name": "AskUserQuestion",
                "tool_input": .object(["questions": .array([.object(["question": .string(words + "\nPick one.")])])])
            ]))
        #expect(!s.asksPermission, "\(s.summary)")
        s.summary = "Allow DELETE FROM users?"
        #expect(s.asksPermission)
    }
}

/// A limit that ran out: when it resets, the sessions that stopped at it, not one that went on by itself or ended before.
@Test func aLimitResetFindsTheSessionsItStopped() throws {
    let now = Date(), until = now.addingTimeInterval(3600)
    func reading(_ p: Double, _ at: Date?) -> UsageGet.Result.Reading {
        let limit = UsageGet.Limit(kind: "session", percent: p, resets: nil)
        return .init(agent: "codex", limit: limit, resetAt: at, window: nil, readAt: nil)
    }
    var r = LimitResets()
    #expect(r.update([reading(80, until)], now: now).isEmpty)
    #expect(r.update([reading(100, until)], now: now) == ["codex"])
    #expect(r.update([reading(100, until)], now: now).isEmpty)   // told once
    #expect(r.update([reading(100, until.addingTimeInterval(60))], now: now) == ["codex"])   // a later reset
    let f = try #require(r.full["codex"])
    func s(_ status: AgentStatus, _ at: TimeInterval, agent: String = "codex") -> Session {
        var x = session(status, agent: agent)
        x.statusAt = now.addingTimeInterval(at)
        return x
    }
    let stoppedAtIt = s(.done, 5), wentOn = s(.working, 3700), before = s(.done, -600),
        other = s(.done, 5, agent: "claude")
    var told = stoppedAtIt
    told.continueAt = until   // the daemon goes on with this one by itself
    #expect(
        LimitResets.stopped([stoppedAtIt, told, wentOn, before, other], agent: "codex", f).map(\.id) == [stoppedAtIt.id]
    )
    #expect(r.end("codex") != nil && r.full.isEmpty)
}

/// Who could take over from an agent out of plan: the freest first, those without numbers last; the button names the first with room.
@Test func anAgentOutOfPlanHandsToTheFreest() {
    let all = [
        ("claude", "Claude Code"), ("gemini", "Gemini CLI"), ("cursor", "Cursor Agent"), ("codex", "Codex"),
        ("grok", "Grok")
    ]
    let used = ["claude": 100.0, "cursor": 40, "codex": 12, "grok": 100]
    let takers = LimitStop.takers(all.map { (id: $0.0, name: $0.1) }, except: "claude", used: used)
    #expect(takers.map(\.id) == ["codex", "cursor", "gemini"])   // itself and the one that's full are out
    #expect(takers.first?.used == 12 && takers.last?.used == nil)
    #expect(LimitStop.pick(takers)?.id == "codex")
    let tight = LimitStop.takers(
        all.map { (id: $0.0, name: $0.1) }, except: "claude", used: ["codex": 95, "cursor": 92, "grok": 91])
    #expect(LimitStop.pick(tight)?.id == "gemini")   // nothing under 90: the one without numbers
    #expect(LimitStop.pick([]) == nil)
}

/// What a session a limit stopped says, from the stop to the reset, and with Kelp told to go on.
@MainActor @Test func aLimitStopSaysWhereItIs() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    let stopped = try #require(cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date()))
    var s = session(.done)
    #expect(LimitStop.rowLine(s) == nil)
    s.limitHit = LimitHit(kind: "5-hour", resets: "3:40pm", at: stopped)
    let reset = try #require(s.limitHit?.resetAt)
    #expect(cal.dateComponents([.hour, .minute], from: reset) == DateComponents(hour: 15, minute: 40))
    let before = reset.addingTimeInterval(-600), after = reset.addingTimeInterval(600)
    #expect(LimitStop.rowLine(s, now: before)?.text == "resets \(LimitStop.clock(reset, now: before))")
    #expect(LimitStop.rowLine(s, now: after)?.text == "has reset")   // read from the stop, "3:40pm" isn't tomorrow's by then
    #expect(LimitStop.title("Claude Code", s, now: before) == "Claude Code hit its 5-hour limit")
    #expect(LimitStop.title("Claude Code", s, now: after) == "Claude Code: the limit has reset")
    #expect(LimitStop.detail(s, now: before).hasPrefix("Resets at"))
    #expect(LimitStop.banner(try #require(s.limitHit)) == "5 hours · resets 3:40pm")
    s.continueAt = reset.addingTimeInterval(60)
    #expect(LimitStop.rowLine(s, now: before)?.word == "Continues")
    #expect(LimitStop.title("Claude Code", s, now: before).hasPrefix("Claude Code will continue at"))
    #expect(Notifier.category(s) == nil)   // its banner asks nothing typed: the tab has the choices
    let plans = PlanNote.words(AppModel())   // the Agents built-in's words, where the shell shows them
    #expect(s.askLine(mode: "needsYou", plans: plans)?.prefix?.0 == "Continues")
    #expect(s.askLine(mode: "never", plans: plans) == nil)
    #expect(s.askLine(mode: "needsYou")?.prefix?.0 != "Continues")   // without them, no limit line
}

/// While you type, a finished agent's banner waits (a question doesn't); 20 s without a key, it goes; they come as one.
@Test func bannersWaitWhileYouType() {
    let now = Date()
    #expect(TypingHold.holds(question: false, lastKey: now.addingTimeInterval(-5), active: true, now: now))
    #expect(!TypingHold.holds(question: true, lastKey: now.addingTimeInterval(-5), active: true, now: now))   // Needs you: at once
    #expect(!TypingHold.holds(question: false, lastKey: now.addingTimeInterval(-21), active: true, now: now))
    #expect(!TypingHold.holds(question: false, lastKey: now.addingTimeInterval(-5), active: false, now: now))   // Kelp at the back
    #expect(!TypingHold.holds(question: false, lastKey: nil, active: true, now: now))
    let two = TypingHold.summary([("docs", false, "Updated README"), ("perf", true, "missing module sharp")])
    #expect(two.title == "2 agents finished while you were busy")
    #expect(two.body == "docs — Updated README\nperf — Failed: missing module sharp")
    let six = TypingHold.summary((1...6).map { ("w\($0)", false, "") })
    #expect(six.body.split(separator: "\n").count == 5 && six.body.hasSuffix("and 2 more"))
}

/// A child that finished is its parent's to read. One a plan limit stopped isn't: a banner, and its mark on the parent's row.
@MainActor @Test func aLimitStoppedChildIsYours() {
    var s = Session(worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude")
    s.parent = "p"
    s.status = .done
    #expect(Notifier.leftToItsParent(s) && s.shownStatus == .done)
    s.limitHit = LimitHit(kind: "5-hour", resets: "3:40pm", at: Date())
    #expect(!Notifier.leftToItsParent(s) && s.shownStatus == .waiting)
    s.continueAt = Date().addingTimeInterval(60)   // it goes on by itself
    #expect(s.shownStatus == .done)
    s.continueAt = nil
    s.limitHit?.settled = true   // handed on, or put away
    #expect(s.shownStatus == .done)
    s.parent = nil
    s.limitHit = nil
    #expect(!Notifier.leftToItsParent(s))
}

/// A finished turn: a banner, or nothing under 20 s; a question and a failure come however short the turn; settings change each.
@Test func notifyRuleByEvent() {
    let r = NotifyRule()
    #expect(r.level(.done, turn: 240) == .banner)
    #expect(r.level(.done, turn: 8) == .off)
    #expect(r.level(.done, turn: nil) == .banner)   // Kelp just opened: a banner too many beats one missed
    #expect(r.level(.waiting, turn: 2) == .sound)
    #expect(r.level(.error, turn: 2) == .sound)
    #expect(r.level(.working, turn: 240) == .off)
    #expect(NotifyRule(finished: .sound, quietUnder: 0).level(.done, turn: 1) == .sound)
    #expect(NotifyRule(waiting: .off).level(.waiting, turn: 60) == .off)

    let start = Date(timeIntervalSince1970: 1000)
    var worked = Session(cwd: "/x", command: "c", status: .working, createdAt: start), stopped = worked
    stopped.status = .done
    stopped.statusAt = start.addingTimeInterval(45)
    #expect(NotifyRule.turn(stopped, after: worked) == 45)
    #expect(NotifyRule.turn(stopped, after: nil) == nil)
    worked.status = .waiting
    #expect(NotifyRule.turn(stopped, after: worked) == nil)
}

/// A mute reaches the agents under the row; one that ran out stops counting; "For Today" ends at midnight; it survives the store.
@Test func mutesReachTheAgentsBelow() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Helsinki"))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 15, minute: 20)))
    let muted = ["workspace": now.addingTimeInterval(60), "old": now.addingTimeInterval(-60), "agent": Mutes.forever]
    #expect(Mutes.covers(muted, ["session", "workspace", "project"], now: now))
    #expect(Mutes.covers(muted, ["agent", nil, nil], now: now))
    #expect(!Mutes.covers(muted, ["session", nil, "project"], now: now))
    #expect(!Mutes.covers(muted, ["old"], now: now))

    let choices = Mutes.choices(now: now, calendar: calendar).map(\.until)
    #expect(choices[0] == now.addingTimeInterval(3600))
    #expect(
        calendar.dateComponents([.day, .hour, .minute], from: choices[1]) == DateComponents(day: 31, hour: 0, minute: 0)
    )
    #expect(choices[2] == Mutes.forever)
    #expect(Mutes.read(Mutes.value(muted)) == muted)
    #expect(Mutes.read(nil).isEmpty)
    #expect(Mutes.line(until: Mutes.forever) == "Notifications muted")
}

/// The context card says the cache is about to go cold, and that it has; a long time before, it says nothing.
@MainActor @Test func coldCacheIsSaidFromAQuarterOfAnHourBefore() {
    let now = Date(timeIntervalSince1970: 1000)
    #expect(CardModel.coldCache(until: now + 3600, used: 273_000, now: now) == nil)
    #expect(CardModel.coldCache(until: now + 61, used: 273_000, now: now)?.contains("2 min") == true)
    #expect(CardModel.coldCache(until: now - 1, used: 273_000, now: now)?.contains("273k") == true)
}

/// A banner answers a permission, or takes a reply where a quick reply fits (`QuickReply.fits`).
@MainActor @Test func aBannerAnswersAPermissionOrTakesAReply() {
    var stopped = session(.done)
    stopped.limitHit = LimitHit(kind: "5-hour", resets: "3pm")
    let cases: [(Session, String?)] = [
        (session(.waiting, summary: "Allow npm test?"), "permission"),
        (session(.done, summary: "Added the login form"), "reply"), (session(.error), "reply"),
        (session(.working), nil),
        (session(.waiting, summary: "Which file should I edit?"), nil),   // its own menu answers it
        (stopped, nil)   // Continue at its reset says when
    ]
    for (s, category) in cases { #expect(Notifier.category(s) == category, "\(s.status) \(s.summary)") }
}

@MainActor @Test func theSidebarFlagsWhatWantsYou() {
    #expect(session(.waiting).wantsYou)
    #expect(session(.error).wantsYou)
    #expect(session(.done, unread: true).wantsYou)
    #expect(!session(.done, unread: false).wantsYou)   // seen
    #expect(!session(.waiting, agent: "shell").wantsYou)   // a plain terminal never asks
    var failed = session(.idle, unread: true, agent: "shell")
    failed.shellCommand = ShellCommand(line: "make", started: Date(), long: true, ended: Date(), exit: 2)
    #expect(failed.markStatus == .error && !failed.wantsYou)   // nor does a command that failed in one
    #expect(session(.paused, unread: true).wantsYou)   // paused, but it finished and you haven't looked
    #expect(!session(.paused).wantsYou)
    #expect(
        session(.done, unread: true).isNews && !session(.idle, unread: true).isNews
            && !session(.done).isNews)
    #expect(session(.paused, unread: true).isNews)   // bold as long as it's counted
    var cut = session(.paused, unread: true)
    cut.interruptedAt = Date()   // cut short when Kelp closed: bold until looked at, but not a result to count
    #expect(cut.isNews && cut.showsInterrupted && !cut.wantsYou && cut.shownStatus == .paused)
    cut.unread = false
    #expect(!cut.isNews && !cut.showsInterrupted && cut.interrupted)   // looked at, and still offered to go on
}

@MainActor @Test func aProjectTileShowsTheInitialsOfItsFirstTwoWords() {
    #expect(IconTile.initials("AgroStorage") == "AS" && IconTile.initials("AgroTrack") == "AT")   // apart, though both start with A
    #expect(IconTile.initials("kelp-extensions") == "KE" && IconTile.initials("x_post") == "XP")
    #expect(IconTile.initials("vangersert") == "V" && IconTile.initials("Area69-0.83-pc") == "AP")   // words that start with a letter
    #expect(IconTile.initials("2024") == "2" && IconTile.initials("") == "?")
}

@MainActor @Test func aRowShortensTensOfThousandsOfChangedLines() {
    #expect(GitFolders.changes(added: 21670, removed: 0, compact: true).string == "+21.7k")   // generated files: not wider than the name
    #expect(GitFolders.changes(added: 10000, removed: 3, compact: true).string == "+10k −3")
    #expect(GitFolders.changes(added: 9999, removed: 0, compact: true).string == "+9999")
    #expect(GitFolders.changes(added: 21670, removed: 0).string == "+21670")   // a diff's header keeps the count
}

@MainActor @Test func anAgentThatNeedsYouSaysWhatUnderItsName() {
    let ask = session(.waiting, summary: "May I run npm test?").askLine(mode: "needsYou")
    #expect(ask?.prefix?.0 == "Asks:" && ask?.text == "May I run npm test?")
    #expect(session(.error).askLine(mode: "needsYou")?.prefix?.0 == "Failed:")   // no summary: its state in words
    #expect(session(.working, summary: "Editing").askLine(mode: "needsYou") == nil)   // one line unless it needs you
    #expect(session(.working, summary: "Editing").askLine(mode: "always")?.text == "Editing")
    #expect(session(.waiting, summary: "May I?").askLine(mode: "never") == nil)
}

@MainActor @Test func activityNumbersAndPercentagesAreReadable() {
    #expect(ActivityController.percent(0) == "0.0%" && ActivityController.percent(9.94) == "9.9%")
    #expect(ActivityController.percent(10) == "10%" && ActivityController.percent(99.6) == "100%")   // from 10 up no decimals
}

@MainActor @Test func shortcutsShowTheWayMenusDo() {
    func d(_ key: String, _ mods: KeySpec.Modifiers) -> String { KeyBindings.display(KeySpec(key: key, mods: mods)) }
    #expect(d("k", [.shift, .command]) == "⇧⌘K")
    #expect(d("k", [.control, .option, .shift, .command]) == "⌃⌥⇧⌘K")   // the order macOS uses
    #expect(d("\r", [.command]) == "⌘↩" && d("\u{F700}", [.option]) == "⌥↑" && d("\u{7f}", [.command]) == "⌘⌫")
}

/// Build output never reaches a watcher's handler (it's dropped off the main thread); other changes arrive on main.
@MainActor @Test func fileEventsSkipBuildOutput() async throws {
    #expect(FileWatcher.isBuildOutput("/r/node_modules/a/b.js", under: ["/r/"]))
    #expect(!FileWatcher.isBuildOutput("/work/target/r/src/a.rs", under: ["/work/target/r/"]))   // the root's own folders don't count
    #expect(!FileWatcher.isBuildOutput("/elsewhere/.build/x", under: ["/r/"]))
    let dir = tmp().appendingPathComponent("kelp-fw-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
        at: dir.appendingPathComponent("node_modules/x"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var seen: [String] = []
    let w = FileWatcher(root: dir.path, latency: 0.05) { paths in MainActor.assumeIsolated { seen += paths } }
    try Data("a".utf8).write(to: dir.appendingPathComponent("node_modules/x/a.js"))
    try Data("b".utf8).write(to: dir.appendingPathComponent("b.swift"))
    #expect(try await waitFor { seen.contains(where: { $0.hasSuffix("/b.swift") }) })
    #expect(w != nil && seen.contains { $0.hasSuffix("/b.swift") })
    #expect(!seen.contains { $0.contains("/node_modules/") })
}

/// One way to run a program, through the daemon: its code and output, stdin, a timeout that kills it, a launch that
/// fails; and none at all without a daemon.
extension OneAtATime {
    @Test func shellExecRunsAndKills() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let echo = await Shell.exec(rig.app, ["/bin/cat"], input: "hi")
        #expect(echo.code == 0 && echo.stdout == "hi")
        #expect(await Shell.exec(rig.app, ["/bin/sh", "-c", "echo e >&2; exit 3"]).code == 3)
        let t = Date(), slow = await Shell.exec(rig.app, ["/bin/sleep", "5"], timeout: 0.2)
        #expect(slow.code != 0 && Date().timeIntervalSince(t) < 2)
        #expect(await Shell.exec(rig.app, ["/nonexistent/tool"]).code == -1)
        // Where a tool is comes from the daemon's login-shell PATH: the app doesn't start a shell to read it.
        let paths = try await rig.app.get(ProcessWhich(commands: ["git", "kelp-no-such-agent"]))
        #expect(paths["git"]?.hasSuffix("/git") == true && paths["kelp-no-such-agent"] == nil)
        #expect(await AgentAvailability.runs(try #require(paths["git"]), app: rig.app) != nil)
        #expect(await AgentAvailability.runs("/nonexistent/agent", app: rig.app) == nil)
        rig.app.daemon.use(nil)
        #expect(await Shell.exec(rig.app, ["/bin/echo", "hi"]).code == -1)   // the app runs nothing itself
    }

    /// A daemon that's connected and doesn't answer is told apart from one that answers, and from a connection that ended.
    @Test func aHungDaemonIsNoticed() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        #expect(await DaemonLink.answers(rig.client, within: 5))
        let path = rig.root.appendingPathComponent("h.sock").path, fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { path.utf8CString.withUnsafeBytes($0.copyMemory) }
        _ = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        listen(fd, 1)   // never accepted: it connects, and nothing ever answers
        #expect(await !DaemonLink.answers(try RPCClient(socket: path), within: 0.1))
    }

    /// An agent CLI that answered `--version` in the last day isn't started again until it changes.
    @Test func agentThatRanIsNotStartedAgain() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let dir = tmp(), log = dir.appendingPathComponent("log"), cli = dir.appendingPathComponent("agent").path
        func write(_ body: String) throws {
            try "#!/bin/sh\necho >> '\(log.path)'\n\(body)\n".write(toFile: cli, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli)
        }
        func starts() -> Int { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").count }
        try write("exit 0")
        let binary = try #require(await AgentAvailability.runs(cli, app: rig.app))
        let now = Date().timeIntervalSince1970
        #expect(await AgentAvailability.runs(cli, ran: [binary: now], app: rig.app) == binary && starts() == 1)   // remembered
        #expect(
            await AgentAvailability.runs(cli, ran: [binary: now - 2 * 86400], app: rig.app) == binary && starts() == 2)   // a day on: asked again
        try write("exit 1")   // updated, and broken now
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: cli)
        #expect(await AgentAvailability.runs(cli, ran: [binary: now], app: rig.app) == nil && starts() == 3)
    }
}

/// A burst of calls runs once, the last one, after the pause; cancel drops it.
@MainActor @Test func debounceRunsTheLastCallOnce() async throws {
    let d = Debounce()
    var ran: [Int] = []
    for i in 1...3 { d.after(0.05) { ran.append(i) } }
    // A control scheduled after the burst, with a longer delay: once it ran, any other call of the burst would have too.
    let after = Debounce()
    var settled = false
    after.after(0.1) { settled = true }
    #expect(try await waitFor { settled })   // however busy the Mac
    #expect(ran == [3])
    d.after(0.05) { ran.append(4) }
    d.cancel()
    let later = Debounce()
    var control = false
    later.after(0.1) { control = true }   // scheduled after the cancelled one, with a longer delay: once it ran, the other would have
    #expect(try await waitFor { control })
    #expect(control && ran == [3])
}

@MainActor @Test func theTrustSheetShowsEverythingTrustAllows() throws {
    let info = ScriptsList.Result(
        scripts: [.init(name: "test", command: "npm test")], setup: "npm i", tabs: ["claude"], shared: ["node_modules"],
        recipes: ["commit": "also run x"], issueCommand: "Fix {title}", digest: "", trusted: false, file: "")
    let scroll = try #require(KelpFile.trustText(info) as? NSScrollView)
    let text = try #require(scroll.documentView as? NSTextView).string
    for line in [
        "setup: npm i", "test: npm test", "tabs: claude", "shared: node_modules", "issueCommand: Fix {title}",
        "recipe.commit: also run x"
    ] {
        #expect(text.contains(line), "\(line) is missing from the sheet")
    }
}

/// When kelpd doesn't answer, the banner says why it didn't start (what it left in kelpd.err) and the fix when one is
/// known, not only that it isn't running.
@MainActor @Test func theNoServiceBannerSaysWhyTheDaemonDidntStart() throws {
    let root = tmp()
    #expect(DaemonLink.whyNoService(root: root) == DaemonLink.noService)   // nothing left: nothing to add
    try "xcrun: error: invalid active developer path\n".write(
        to: Paths.daemonError(in: root), atomically: true, encoding: .utf8)
    let said = DaemonLink.whyNoService(root: root)
    #expect(
        said.hasPrefix(DaemonLink.noService) && said.contains("invalid active developer path")
            && said.contains("xcode-select --install"))
}

/// An extension's page stays its own: the bridge and what it's handed (settings, the workspace's path) never reach a site
/// or a file the extension didn't ship that a link or a script took the window to.
@Test @MainActor func anExtensionsWindowStaysOnItsOwnPages() {
    let folder = URL(fileURLWithPath: "/tmp/ext/board")
    #expect(ExtWebController.isOwn(URL(fileURLWithPath: "/tmp/ext/board/index.html"), folder))
    #expect(ExtWebController.isOwn(URL(fileURLWithPath: "/tmp/ext/board/pages/b.html"), folder))
    #expect(!ExtWebController.isOwn(URL(string: "https://example.com/index.html")!, folder))
    #expect(!ExtWebController.isOwn(URL(fileURLWithPath: "/tmp/ext/board-evil/index.html"), folder))
    #expect(!ExtWebController.isOwn(URL(fileURLWithPath: "/tmp/ext/board/../other/index.html"), folder))
    #expect(!ExtWebController.isOwn(URL(fileURLWithPath: "/tmp/ext/board"), folder))
}

/// Restart Background Service with a kelpd that doesn't answer (stopped here): it's ended by its pid, and a pid that
/// isn't kelpd's is left alone.
@Test func aHungDaemonIsStoppedByItsPid() async throws {
    let kelp = try #require(ProcessInfo.processInfo.environment["KELP_TRAMPOLINE"])
    let d = Process(), other = Process()
    d.executableURL = URL(fileURLWithPath: kelp).deletingLastPathComponent().appendingPathComponent("kelpd")
    d.environment = ProcessInfo.processInfo.environment.merging(["KELP_HOME": tmp().path]) { $1 }
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["30"]
    try d.run()
    try other.run()
    // Only what this test started; SIGKILL, as a stopped kelpd would hold a SIGTERM until it's continued.
    defer { for p in [d, other] where p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    kill(d.processIdentifier, SIGSTOP)
    await DaemonLink.stop(other.processIdentifier)
    #expect(other.isRunning)
    await DaemonLink.stop(d.processIdentifier)
    #expect(try await waitFor { !d.isRunning })
    #expect(!d.isRunning && d.terminationReason == .uncaughtSignal)
}

/// The glow's frame is a band with a hole under either fill rule: the shadow path is filled non-zero, and a hole that
/// filled in would glow over the whole pane.
@MainActor @Test func theGlowsFrameHasAHoleUnderTheShadowsRule() {
    // A pane's square-ish corners and a tab's capsule alike: the middle is never part of the light.
    for (rect, r) in [
        (CGRect(x: 0, y: 0, width: 200, height: 100), 6.0), (CGRect(x: 0, y: 0, width: 160, height: 28), 14.0)
    ] {
        let p = EdgeGlow.frame(around: rect, radius: r)
        #expect(
            !p.contains(CGPoint(x: rect.midX, y: rect.midY), using: .winding)
                && !p.contains(CGPoint(x: rect.midX, y: rect.midY), using: .evenOdd))
        #expect(p.contains(CGPoint(x: -10, y: rect.midY), using: .winding))
    }
}

@Test func limitAlertsFireOncePerLevel() {
    func u(_ p: Double) -> UsageGet.Result {
        .init(claude: [], codex: [], plans: ["grok": [.init(kind: "week", percent: p, resets: "Sat")]])
    }
    var a = LimitAlerts()
    #expect(a.update(u(85)).isEmpty)   // baseline: already full at launch
    #expect(a.update(u(90)).isEmpty)
    #expect(a.update(u(96)).map(\.level) == [95])
    #expect(a.update(u(99)).isEmpty)
    #expect(a.update(u(10)).isEmpty)   // window reset
    #expect(a.update(u(81)).map(\.level) == [80])
}

@Test func limitAlertsFollowTheChosenLevel() {
    func u(_ p: Double) -> UsageGet.Result {
        .init(claude: [], codex: [], plans: ["grok": [.init(kind: "week", percent: p, resets: nil)]])
    }
    var a = LimitAlerts()
    #expect(a.update(u(50), first: 70).isEmpty)
    #expect(a.update(u(72), first: 70).map(\.level) == [70])
    #expect(a.update(u(99), first: nil).isEmpty)   // off
    #expect(LimitAlerts.levels(first: 95) == [95])
}

@Test func staleLimitReadingsDontAlert() {
    let now = Date()
    func u(_ ago: Double) -> UsageGet.Result {
        .init(
            claude: [], codex: [], plans: ["grok": [.init(kind: "week", percent: 99, resets: nil)]],
            plansReadAt: ["grok": now.timeIntervalSince1970 - ago])
    }
    #expect(u(60).fresh(now: now).count == 1)
    #expect(u(7200).fresh(now: now).isEmpty)
}

@Test func limitForecastWarnsOnlyWhenItFillsBeforeItResets() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func u(_ p: Double) -> UsageGet.Result {
        .init(claude: [], codex: [], plans: ["grok": [.init(kind: "session", percent: p, resets: "in 4h")]])
    }
    var f = LimitForecast()
    let key = LimitForecast.key("grok", "session")
    f.record(u(20), now: t0)
    #expect(f.untilFull(key, now: t0) == nil)   // one reading tells no pace
    f.record(u(30), now: t0.addingTimeInterval(600))   // 1 point a minute
    let now = t0.addingTimeInterval(600)
    #expect(abs((f.untilFull(key, now: now) ?? 0) - 70 * 60) < 1)
    #expect(f.warning(key, resetAt: now.addingTimeInterval(4 * 3600), now: now) != nil)   // full in 70 min, resets in 4 h
    #expect(f.warning(key, resetAt: now.addingTimeInterval(3600), now: now) == nil)   // resets first
    f.record(u(5), now: t0.addingTimeInterval(1500))   // the window reset
    #expect(f.untilFull(key, now: t0.addingTimeInterval(1500)) == nil)
}

@Test func resetTimesParse() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_792_000_000)   // 2026-10-14 17:46 UTC
    #expect(ResetTime.parse("in 1h 30m", now: now, calendar: cal) == now.addingTimeInterval(5400))
    #expect(ResetTime.parse("in 3d", now: now, calendar: cal) == now.addingTimeInterval(3 * 86400))
    let three = ResetTime.parse("3pm", now: now, calendar: cal)
    #expect(three.map { cal.component(.hour, from: $0) } == 15 && three! > now)
    #expect(ResetTime.parse("7:40am", now: now, calendar: cal).map { cal.component(.minute, from: $0) } == 40)
    #expect(ResetTime.parse("Oct 20 at 5am", now: now, calendar: cal).map { cal.component(.day, from: $0) } == 20)
    #expect(ResetTime.parse("Nov 23", now: now, calendar: cal).map { cal.component(.month, from: $0) } == 11)
    // A date with no time that is today is still to come today; one that has passed is next year's.
    let today = ResetTime.parse("Oct 14", now: now, calendar: cal)
    #expect(today.map { cal.isDate($0, inSameDayAs: now) && $0 > now } == true, "\(String(describing: today))")
    let printed = DateFormatter()
    printed.locale = Locale(identifier: "en_US_POSIX")
    printed.dateFormat = "MMM d"
    #expect(ResetTime.shown(printed.string(from: now), now: now) == now.formatted(.dateTime.month(.abbreviated).day()))
    let month = UsageView.Line(label: "Month", used: 0.5, resets: "Oct 14", resetAt: today, window: 30 * 86400)
    #expect(month.pace(now: now).map { $0 > 0.96 && $0 < 1 } == true)
    #expect(
        ResetTime.parse("Oct 13", now: now, calendar: cal).map { cal.dateComponents([.year, .month, .day], from: $0) }
            == DateComponents(year: 2027, month: 10, day: 13))
    let codex = ResetTime.parse("Oct 30, 2026 3:40 PM", now: now, calendar: cal)
    #expect(
        codex.map { cal.dateComponents([.month, .day, .hour, .minute], from: $0) }
            == DateComponents(month: 10, day: 30, hour: 15, minute: 40))
    #expect(ResetTime.parse("soon", now: now, calendar: cal) == nil)
    #expect(ResetTime.parse("7", now: now, calendar: cal) == nil)
    let grok = ResetTime.parse("October 20, 19:36", now: now, calendar: cal)
    #expect(
        grok.map { cal.dateComponents([.month, .day, .hour, .minute], from: $0) }
            == DateComponents(month: 10, day: 20, hour: 19, minute: 36))
    // Whichever agent said it, one way; what can't be read stays, and a date with no time gets none.
    #expect(
        ResetTime.shown("Oct 20 at 5am", now: now, calendar: cal)
            == ResetTime.shown(cal.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 5)) ?? now, now: now)
    )
    #expect(ResetTime.shown("soon", now: now, calendar: cal) == "soon")
    #expect(!ResetTime.shown("Nov 23", now: now, calendar: cal).contains(":"))
}

/// A folder's CI mark: a run shows while it goes; a pass that lands while you're elsewhere waits in the sidebar until you
/// open the folder, then stays on the branch chip for its minute; a failure shows wherever it is.
@MainActor @Test func aPassedCIWaitsInTheSidebarUntilItsFolderIsOnScreen() async throws {
    _ = testHome
    let m = AppModel(builtins: Builtins.tested)
    m.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-ci-atlas")]
    m.worktrees = [
        Worktree(id: "w1", repoId: "r1", branch: "main", path: "/tmp/kelp-ci-atlas"),
        Worktree(id: "w2", repoId: "r1", branch: "fix", path: "/tmp/kelp-ci-atlas-fix")
    ]
    func ci(_ status: String, _ conclusion: String? = nil) {
        let run = CIRuns.Run(
            id: 1, title: "", workflow: "CI", status: status, conclusion: conclusion, event: "push", url: "",
            createdAt: "")
        m.land(CIEvent(worktree: "w1", result: CIRunsList.Result(branch: "main", runs: [run], workflows: [])))
    }
    let b = RowMarks.of(m)
    m.workbench.workspaceId = "w2"   // its own worktree: not w1's folder
    ci("in_progress")
    #expect(try await waitFor { b.sidebarCI("w1") == .running })
    #expect(b.sidebarCI("w1") == .running && b.chipCI("w1") == .running)
    await mainActorTurns()   // the badges see it run before it passes, as with reads seconds apart
    ci("completed", "success")
    #expect(try await waitFor { b.sidebarCI("w1") == .passed })
    m.workbench.workspaceId = "w1"
    #expect(try await waitFor { b.sidebarCI("w1") == nil })
    #expect(b.sidebarCI("w1") == nil && b.chipCI("w1") == .passed)   // seen: off the sidebar, on the chip for a minute
    ci("completed", "failure")
    #expect(try await waitFor { b.chipCI("w1") == .failed })
    #expect(b.sidebarCI("w1") == .failed && b.ciLine("w1") == "CI: Failed · CI")
}

/// Accounts that couldn't be read aren't an empty list: one saved after it would write over the profiles there are.
@MainActor @Test func accountsNotReadAreNotAnEmptyList() async {
    _ = NSApplication.shared   // the banner that says so looks for a window
    #expect(await Accounts.load(AppModel()) == nil)   // no daemon to read them from
    // Saved as every setting is: the app's copy shows it at once, not only after the daemon's echo.
    let m = AppModel()
    Accounts.save(m, [AccountProfile(name: "work", agent: "claude", dir: "/tmp/w")])
    #expect(m.settings[SettingKeys.accounts].count == 1)
}

/// A workspace row's chats come from an index made once per change of the sessions, not a scan per row: it follows
/// each change, in place ones too.
@MainActor @Test func aWorkspacesChatsFollowTheSessions() {
    let m = AppModel()
    m.sessions = [
        Session(id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working),
        Session(id: "t", worktreeId: "w1", cwd: "/", command: "zsh", agent: "shell"),
        Session(id: "b", worktreeId: "w2", cwd: "/", command: "codex", agent: "codex")
    ]
    #expect(m.liveChats(in: "w1").map(\.id) == ["a"])   // the terminal isn't a chat
    m.sessions[0].status = .exited
    #expect(m.liveChats(in: "w1").isEmpty)
    m.sessions.append(Session(id: "c", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude"))
    #expect(m.liveChats(in: "w1").map(\.id) == ["c"] && m.liveChats(in: "w2").map(\.id) == ["b"])
}

/// After "Later" on an update, the service still running is the one from before it: a call it doesn't know says so and
/// how to fix it, not "method not found". Other errors say what they said.
@Test(arguments: [
    (RPCError.methodNotFound, "Kelp’s service is older than the app: restart it to use this."),
    (RPCError.invalidParams("no such session"), "no such session")
])
@MainActor func aCallTheOlderServiceDoesntKnowSaysToRestartIt(error: RPCError, shown: String) {
    #expect(AppModel.message(error) == shown)
}
