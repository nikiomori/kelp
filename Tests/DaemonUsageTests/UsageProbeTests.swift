import AgentData
import Agents
import Core
import CoreUsage
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// Codex's limits come from its app server, asked over a terminal (with its input closed it quits before answering);
/// the questions the terminal echoes back aren't taken for the answer.
@Test func codexLimitsComeFromItsAppServer() throws {
    let fake = tmp().appendingPathComponent("codex")
    try """
    #!/bin/bash
    [ "$1" = app-server ] || exit 1
    while IFS= read -r l; do
      case "$l" in *'"id":2'*) echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":14,"resetsAt":1792715745},"secondary":{"usedPercent":2}}}}';; esac
    done
    """.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let l = try #require(AgentUsage.codexLimits(path: fake.path))
    #expect(
        l.primaryUsedPercent == 14 && l.primaryResetsAt == Date(timeIntervalSince1970: 1_792_715_745)
            && l.secondaryUsedPercent == 2)
}

/// A ChatGPT plan used in oh-my-pi is read from `omp usage --json` for that provider, which prints and quits as
/// Claude's `-p /usage` does; what omp writes to stderr comes along and is left out.
@Test func ompsChatGPTPlanComesFromItsUsageCommand() throws {
    let probe = try #require(AgentUsage.planProbes.first { $0.agent == "omp" })
    let fake = tmp().appendingPathComponent("omp")
    try #"""
    #!/bin/bash
    [ "$1" = usage ] && [[ " $* " == *" --json "* && " $* " == *" --provider openai-codex "* ]] || exit 1
    echo '{"reports":[{"limits":[{"id":"openai-codex:primary","window":{"durationMs":18000000},"amount":{"used":14,"unit":"percent"}}]}]}'
    echo 'warning: a newer omp is out' >&2
    """#.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let printed = try #require(Subprocess.printed([fake.path] + probe.printArgs, path: "/usr/bin:/bin", timeout: 10))
    #expect(probe.parse(printed) == [.init(kind: "session", percent: 14, resets: nil)])
}

/// Antigravity's usage is read from `agy usage --json`, and from `agy -p /usage` when an older agy has no `usage`.
@Test(arguments: [
    (
        #"echo '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","#
            + #""remaining_fraction":0.85}]}]}}}'"#,
        15.0
    ),
    (#"echo 'Error: unexpected argument "usage".' >&2; exit 2"#, 9.0)
])
func antigravityUsageIsReadAsJSONThenAsText(usage: String, used: Double) throws {
    let probe = try #require(AgentUsage.planProbes.first { $0.agent == "antigravity" })
    let fake = tmp().appendingPathComponent("agy")
    try """
    #!/bin/bash
    [ "$1 $2" = "usage --json" ] && { \(usage); exit; }
    [ "$1 $2" = "-p /usage" ] && printf 'Gemini Models\tWeekly Limit Remaining\t91%%\n' && exit
    exit 1
    """.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let (readings, _) = AgentUsage.printed(probe, path: fake.path, search: "/usr/bin:/bin")
    #expect(readings.map(\.kind) == ["Gemini week"] && readings.first?.percent.rounded() == used)
}

/// The app server's reading is the default account's: when the default logged none, it comes first and a profile's
/// reading stays (it used to take the profile's place).
@Test func codexAppServerLimitsAreTheDefaultAccounts() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let home = tmp(), work = tmp(), day = work.appendingPathComponent("sessions/2026/10/20")
    d.agentUsage.conversations.homes.withLock {
        $0 = (home.appendingPathComponent("projects"), home.appendingPathComponent("sessions"))
    }
    try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    try
        #"{"timestamp":"2026-10-20T00:00:00.000Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":80}}}}"#
        .write(to: day.appendingPathComponent("rollout-1.jsonl"), atomically: true, encoding: .utf8)
    _ = try await c.call(SettingsSet(key: "usage.readPlans", value: .bool(false)))   // no real probe
    _ = try await c.call(
        SettingsSet(
            key: "accounts.profiles",
            value: .array([.obj(["name": "work", "agent": "codex", "dir": .string(work.path)])])))
    d.agentUsage.codexLive.withLock {
        $0.limits = CodexUsage.limits(rateLimits: ["primary": ["usedPercent": 14]], at: Date())
    }
    #expect(try await c.call(UsageGet(force: true)).codex.map(\.primaryUsedPercent) == [14, 80])
}

/// Cursor's Free plan reads "Included 0% used" after its last request: a session's "hit your usage limit" holds 100% until the cycle moves on.
@Test func aPlanHitHoldsOverTheProbeUntilItsCycleEnds() throws {
    let usage = { (resets: String) in
        LimitScreens.parseCursorUsage("Usage • Free   Resets \(resets)\nIncluded   0% used\nAuto   0% used")
    }
    var s = AgentUsage.PlanState()
    s.hits = [
        try #require(
            LimitScreens.parseCursorLimitHit("You've hit your usage limit … your monthly cycle ends on 11/23/2026."))
    ]
    s.read(usage("Nov 23"))
    #expect(s.readings.map(\.percent) == [100, 0])
    s.read(usage("Dec 23"))
    #expect(s.readings.map(\.percent) == [0, 0] && s.hits.isEmpty)
}

/// A probe still running when the daemon stops ends with it, even an agent that ignores the hangup: after `exit` its own
/// `defer` never runs, and a probe's Grok left on the dead terminal spun a core for a day.
@Test func aRunningUsageProbeEndsWithTheDaemon() async throws {
    let open = OpenProbes(), pidFile = tmp().path + "-pid"
    let probe = AgentUsage.PlanProbe(
        agent: "grok", command: "grok", every: 1800, ready: { $0.contains("never") }, parse: { _ in [] })
    let argv = ["/bin/bash", "-c", "trap '' HUP TERM; echo $$ > \(pidFile); while :; do sleep 0.1; done"]
    Thread.detachNewThread { _ = AgentUsage.probe(probe, argv: argv, cwd: tmp().path, open: open) }
    let readPid = {
        (try? String(contentsOfFile: pidFile, encoding: .utf8)).flatMap {
            Int32($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    #expect(try await waitFor(5) { readPid() != nil })
    let pid = try #require(readPid())
    Sessions.waitGone(open.endAll())
    // waitGone gives up at 10 s; under TSan on a shared runner the reaping can take longer
    #expect(try await waitFor(30) { kill(pid, 0) != 0 })
}

/// Only agents with a session lately have their limits read: an installed one never used isn't launched every half hour,
/// and one used stays read for two weeks after the store forgot its session.
@Test func onlyAgentsUsedLatelyAreProbed() throws {
    let d = try Daemon(root: tmp())
    defer { d.stop() }
    let u = d.agentUsage
    #expect(u.readUsedLately().isEmpty)
    let s = Session(cwd: "/tmp", command: "grok", agent: "grok", status: .exited)
    try d.store.save(s)
    #expect(u.readUsedLately() == ["grok"])
    try d.store.delete(s)   // pruned: the mark remembers it
    #expect(u.readUsedLately() == ["grok"])
    #expect(u.readUsedLately(now: Date() + AgentUsage.probeLately + 3600).isEmpty)
}

/// The limits are asked every 10 s; which agents ran lately is read from the store at most once an hour.
@Test func whichAgentsRanLatelyIsReadHourly() throws {
    let d = try Daemon(root: tmp())
    defer { d.stop() }
    let u = d.agentUsage, now = Date()
    #expect(u.usedLately(now: now).isEmpty)
    try d.store.save(Session(cwd: "/tmp", command: "grok", agent: "grok", status: .exited))
    #expect(u.usedLately(now: now + 60).isEmpty)
    #expect(u.usedLately(now: now + 3601) == ["grok"])
}

/// An agent nobody uses is read every 25 minutes, not every 10: a turn since the reading, one going on, or a limit
/// that reset since bring it back to its own clock.
@Test func anAgentNobodyUsesIsProbedLessOften() throws {
    let now = Date(), read = now.addingTimeInterval(-700)
    var idle = AgentUsage.PlanState(at: read, readAt: read)
    #expect(!idle.due(every: 600, now: now))
    #expect(idle.due(every: 600, now: now.addingTimeInterval(AgentUsage.idleEvery)))
    var used = idle
    used.usedAt = now.addingTimeInterval(-60)
    #expect(used.due(every: 600, now: now))
    var working = idle
    working.usedAt = read.addingTimeInterval(-60)
    working.working = true
    #expect(working.due(every: 600, now: now))
    idle.readings = [.init(kind: "session", percent: 90, resets: "in 5m")]   // reset 5 minutes after the reading
    #expect(idle.due(every: 600, now: now))
}

/// A finished chat marked read, renamed or moved has used nothing since its plan was read, so no reading is asked for:
/// each is a whole run of the agent. Its next turn's end asks for one.
@Test(arguments: ["claude", "codex"])
func onlyATurnsEndAsksForAPlanReading(agent: String) async throws {
    let w = try await world(agents: [
        AgentManifest(id: agent, name: agent, command: "/bin/bash", args: ["-c", staysUp, "x"])
    ])
    defer { w.d.stop() }
    let usage = w.d.agentUsage, screen = try await firstWorkspace(w)
    let other = try await w.c.call(WorkspaceCreate(repoId: w.repo.id))
    let chat = try await w.c.call(SessionCreate(worktreeId: screen.id, agent: agent))
    func turn() async throws {
        for event in ["working", "done"] { _ = try await w.c.call(SessionHook(id: chat.id, event: event)) }
        await saved(w, chat.id)
    }
    func tried() -> Date? {
        agent == "codex" ? usage.codexLive.withLock { $0.at } : usage.plans.withLock { $0[agent]?.at }
    }
    try await turn()
    let now = Date()   // the plan is read after that turn
    usage.plans.withLock { $0[agent] = .init(at: now, readAt: now) }
    usage.codexLive.withLock { $0.at = now }
    _ = try await w.c.call(SessionMarkRead(id: chat.id))
    _ = try await w.c.call(SessionRename(id: chat.id, title: "Mine"))
    _ = try await w.c.call(SessionMove(id: chat.id, worktreeId: other.id))
    await saved(w, chat.id)
    let record = try #require(w.d.sessions.existing(chat.id)?.snapshot)
    #expect(!record.unread && record.title == "Mine" && record.worktreeId == other.id && record.status == .done)
    #expect(tried() == now && usage.plans.withLock { $0[agent]?.usedAt } == nil)
    try await turn()
    #expect(try #require(tried()) < now)
}

/// However a turn ends, nobody uses the plan any more: one stopped with Esc leaves its chat idle, and a chat can be
/// paused or closed in the middle of one.
@Test func aPlanIsInUseOnlyWhileAChatWorks() throws {
    let d = try Daemon(root: tmp()), now = Date()
    defer { d.stop() }
    let usage = d.agentUsage
    usage.plans.withLock { $0["claude"] = .init(at: now, readAt: now) }
    var chat = Session(cwd: "/tmp", command: "claude", agent: "claude")
    for status in AgentStatus.allCases {
        chat.status = .working
        usage.heard(chat)
        #expect(usage.plans.withLock { $0["claude"]?.working } == true)
        chat.status = status
        usage.heard(chat)
        #expect(usage.plans.withLock { $0["claude"]?.working } == (status == .working), "\(status)")
    }
}

/// A turn that ends while its agent is being read isn't in that reading, so the chat still asks for the next one.
@Test func aTurnEndingDuringAPlanReadingIsNotInIt() async throws {
    let d = try Daemon(root: tmp())
    defer { d.stop() }
    let usage = d.agentUsage
    let chat = OSAllocatedUnfairLock(
        initialState: Session(cwd: "/tmp", command: "claude", agent: "claude", status: .working))
    usage.usedLatelyRead.withLock { $0 = (Date(), ["claude"]) }
    let probe = AgentUsage.PlanProbe(
        agent: "claude", command: "/bin/echo", every: 600,
        parse: { _ in
            chat.withLock { $0.status = .done }
            return [.init(kind: "session", percent: 14, resets: nil)]
        }, printArgs: ["14%"])
    usage.refreshPlansIfStale([probe])
    #expect(try await waitFor { usage.plans.withLock { $0["claude"]?.running == false } })
    let tried = try #require(usage.plans.withLock { $0["claude"]?.at })
    usage.heard(chat.withLock { $0 })
    #expect(try #require(usage.plans.withLock { $0["claude"]?.at }) < tried)
}

/// The usage indexes an older parser left (a lower number in the name) go when the daemon starts; the ones in use and
/// any other file stay.
@Test func oldUsageIndexesAreRemoved() throws {
    let root = tmp()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let names = [
        "usage-index-2.json", "usage-index-3.json", "usage-index-codex-1.json", "usage-index-codex-2.json",
        "usage-index.json", "notes.json", "usage-index-3.json.part"
    ]
    for name in names { FileManager.default.createFile(atPath: root.appendingPathComponent(name).path, contents: nil) }
    AgentUsage.dropOldIndexes(in: root, keeping: ["usage-index-3.json", "usage-index-codex-2.json"])
    let left = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    #expect(left == ["notes.json", "usage-index-3.json", "usage-index-3.json.part", "usage-index-codex-2.json"])
}
