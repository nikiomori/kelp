import AppKit
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import Core
@testable import KelpKit

private let t0 = Date(timeIntervalSince1970: 1_000_000)

/// A terminal whose shell runs `command`: long (10 s or more) unless said, still running unless it has an `exit`.
private func terminal(
    _ command: String? = "make test", long: Bool = true, exit: Int? = nil, unread: Bool = false, started: Date = t0
) -> Session {
    var s = Session(id: "t", cwd: "/", command: "zsh", agent: Session.shellAgent, unread: unread)
    s.shellCommand = command.map {
        ShellCommand(
            line: $0, started: started, long: long ? true : nil, ended: exit.map { _ in started + 192 }, exit: exit)
    }
    return s
}

/// The tab of a terminal shows its long command: working, then done (news while unread) or failed with its exit code in
/// the tooltip's words. A plain terminal, a short command and a shell that ended show nothing.
@MainActor
@Test(arguments: [
    (terminal(), AgentStatus?.some(.working), AgentStatus.working.words),
    (terminal(exit: 0, unread: true), .done, AgentStatus.done.words),
    (terminal(exit: 2, unread: true), .error, "Failed · exit 2"),
    (terminal(long: false, exit: 1), nil, AgentStatus.idle.words),
    (terminal(nil), nil, AgentStatus.idle.words)
])
func aTerminalsTabShowsItsCommand(session: Session, mark: AgentStatus?, words: String) {
    #expect(TabBadge.of(session, meter: nil).status == mark)
    #expect(session.statusWords == words)
    var ended = session
    ended.status = .exited
    #expect(TabBadge.of(ended, meter: nil).status == nil)
}

/// An ended command's tab keeps the done or failed its program reported last, red and ringed while unread when it
/// failed; its own failed exit code, or a crash, marks it failed first. A signal that stops it (⌃C) doesn't, nor does a
/// terminal's last command.
@MainActor
@Test(arguments: [
    (Session.customAgent, AgentStatus?.none, 0, AgentStatus?.some(.exited)),
    (Session.customAgent, .done, 0, .done),
    (Session.customAgent, .error, 0, .error),
    (Session.customAgent, .done, 2, .error),
    (Session.customAgent, nil, 2, .error),
    (Session.customAgent, nil, 139, .error),   // a segmentation fault
    (Session.customAgent, nil, 130, .exited),   // ⌃C
    (Session.shellAgent, nil, 1, nil)
])
func anEndedCommandsTabKeepsItsLastReport(agent: String, report: AgentStatus?, code: Int, mark: AgentStatus?) {
    var s = Session(cwd: "/", command: "make test", agent: agent, status: .exited, unread: true)
    s.exitCode = code
    s.lastReport = report
    let badge = TabBadge.of(s, meter: nil)
    #expect(badge.status == mark && (badge.attention == .systemRed) == (mark == .error))
}

/// Only the record that ends the long command that was running is its end: news to tell and to mark.
@MainActor
@Test(arguments: [
    (terminal(), terminal(exit: 0), true),
    (terminal(), terminal(exit: 2), true),
    (terminal(), terminal(exit: 130), false),   // stopped with ⌃C
    (terminal(long: false), terminal(long: false, exit: 0), false),   // short
    (terminal(exit: 0), terminal(exit: 0), false),   // already told
    (terminal(started: t0 - 600), terminal(exit: 0), false)   // the end of another command
])
func aLongCommandsEndIsToldOnce(old: Session, new: Session, ends: Bool) {
    #expect(new.endsLongCommand(after: old) == ends)
}

/// A command that passed is news on a tab out of sight; on the tab in front it was seen to end.
@MainActor @Test func aCommandThatEndsInFrontIsNoNews() {
    _ = NSApplication.shared   // Kelp isn't the app in front in a test
    let m = AppModel(builtins: [])
    #expect(m.sawEnd("t", seen: ["t"]) && !m.sawEnd("t", seen: ["other"]))
    m.handle(terminal())
    m.handle(terminal(exit: 0, unread: true))
    #expect(m.session("t")?.unread == true)
}

/// The notification for a command that ended while Kelp was behind, its time worded as an agent's turn is.
@MainActor @Test func aCommandsBannerSaysHowItEnded() {
    let failed = ShellCommand(line: "make test", started: t0, long: true, ended: t0 + 192, exit: 2)
    let banner = Notifier.commandBanner(failed, place: "Kelp · Fix login redirect", name: "zsh")
    #expect(banner.title == "make test failed")
    #expect(banner.body == "Exit 2 after 3m, in Kelp · Fix login redirect")
    var passed = failed
    passed.exit = 0
    passed.ended = t0 + 42
    #expect(Notifier.commandBanner(passed, place: "", name: "zsh") == ("make test finished", "After 42s"))
    passed.line = ""   // a line bash's history didn't keep
    #expect(Notifier.commandBanner(passed, place: "", name: "zsh").title == "zsh finished")
}

/// ⌘↑ and ⌘↓ go to the previous and next prompt in the terminal in front; no other command takes the keys, and with no
/// terminal in front they're off, so an editor keeps them.
@MainActor @Test func theKeysThatJumpToAPromptAreATerminalsOnly() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    _ = NSApplication.shared
    rig.app.extensions.reload()
    for (id, key) in [("terminal.previousPrompt", "cmd+up"), ("terminal.nextPrompt", "cmd+down")] {
        #expect(rig.app.extensions.key(id) == KeySpec(key))
        let others = rig.app.extensions.all.commands.map(\.id).filter {
            $0 != id && rig.app.extensions.key($0) == KeySpec(key)
        }
        #expect(others.isEmpty, "\(others)")
        #expect(rig.app.extensions.command(id)?.enabled?() == false)
    }
}

/// The hover card says which program reports a session's status, when one named itself.
@Test func aSessionsCardNamesTheProgramThatReports() {
    var s = Session(cwd: "/", command: "zsh", agent: Session.shellAgent)
    #expect(s.reporterLine == nil)
    s.reportedBy = "codex"
    #expect(s.reporterLine == "Reported by codex")
}

/// A terminal's program told news (a desktop notification, a done report): a banner when its line is new, or news
/// again once seen. A chat's done is told with its change of status, and a line that says nothing isn't told.
@MainActor
@Test(arguments: [
    (Session?.none, "Build finished", true, true),
    (told("Build finished"), "Build finished", true, false),
    (told("Build finished", unread: false), "Build finished", true, true),
    (told("Build finished"), "All passed", true, true),
    (Session?.none, "", true, false),
    (Session?.none, "Build finished", false, false)
])
func aTerminalsProgramToldItsNews(old: Session?, line: String, terminal: Bool, banner: Bool) {
    var now = told(line)
    if !terminal { now.agent = "claude" }
    #expect(Notifier.tells(now, after: old) == banner)
}

private func told(_ line: String, unread: Bool = true) -> Session {
    var s = Session(id: "t", cwd: "/", command: "zsh", agent: Session.shellAgent, unread: unread)
    s.status = .done
    s.summary = line
    return s
}
