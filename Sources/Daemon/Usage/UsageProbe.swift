import AgentData
import Agents
import Core
import Foundation
import os

/// Reads plan limits as the agents themselves show them in `/usage` (Claude Code, Grok, Antigravity, Kimi, Copilot,
/// Cursor, oh-my-pi). A hidden copy of the agent opens that screen now and then and quits, so no tokens are spent and
/// Kelp never touches their credentials.
/// Limit: pi has no such screen, so a ChatGPT plan used only in pi shows no limits (reading pi's saved login would
/// touch its credentials).
extension AgentUsage {
    struct PlanProbe: Sendable {
        let agent: String, command: String, every: TimeInterval
        var ready: @Sendable (String) -> Bool = { _ in true }   // its prompt is drawn
        var shown: @Sendable (String) -> Bool = { _ in true }   // the usage screen has loaded
        let parse: @Sendable (String) -> [LimitScreens.Reading]
        var env: [String: String] = [:]   // extra launch env (e.g. Kimi's trust-this-run)
        var answersTrust = false   // its "trust this folder?" defaults to trusting for this run only (Copilot)
        /// Arguments that make the agent print the usage and exit without a terminal. Nothing opens, so no session or
        /// prompt history is left (Claude's `-p`).
        var printArgs: [String] = []
        /// The same for an older version of the agent, tried when `printArgs` read nothing (an agy before `usage`).
        var olderPrintArgs: [String] = []
    }
    struct PlanState {
        var readings: [LimitScreens.Reading] = []
        /// When it was last tried, and when the last reading that worked began: a turn that ended by then is in it.
        var at: Date?, readAt: Date?
        var running = false
        /// How many probes in a row read nothing. Each retry waits twice as long.
        var fails = 0
        /// Limits a session saw run out that `/usage` doesn't show (Cursor's Free plan reads 0% after its last
        /// request). They are held over the probe's readings until the probe's reset date for that limit moves on.
        var hits: [LimitScreens.Reading] = []
        /// When a session of the agent last began or ended a turn, and whether the last one heard of began one.
        var usedAt: Date?, working = false

        /// Whether the probe is due, `every` seconds after the last try. While nobody uses the agent (no turn since the
        /// reading, none going on) and none of its limits has reset since, it is due only every `idleEvery`. Only use
        /// elsewhere (claude.ai) moves the plan then, and a probe costs a whole run of the agent.
        func due(every: TimeInterval, now: Date = Date()) -> Bool {
            let since = now.timeIntervalSince(at ?? .distantPast)
            guard let readAt, !working, (usedAt ?? .distantPast) < readAt,
                !readings.contains(where: { reading in
                    reading.resets.flatMap { ResetTime.parse($0, now: readAt) }.map { $0 > readAt && $0 <= now }
                        ?? false
                })
            else { return since > every }
            return since > max(every, AgentUsage.idleEvery)
        }

        /// Takes the probe's fresh readings, with each hit that is still in its cycle laid over the reading of its
        /// kind.
        mutating func read(_ fresh: [LimitScreens.Reading], began: Date = Date()) {
            hits.removeAll { h in fresh.contains { $0.kind == h.kind && $0.resets != h.resets } }
            readings = fresh
            for index in readings.indices {
                if let hit = hits.first(where: { $0.kind == readings[index].kind }) {
                    readings[index].percent = max(readings[index].percent, hit.percent)
                }
            }
            readAt = began
        }
    }

    /// Records that a session printed that `agent`'s plan ran out.
    func recordPlanHit(_ agent: String, _ readings: [LimitScreens.Reading]) {
        plans.withLock { plans in
            var plan = plans[agent] ?? PlanState()
            // When what it printed has no reset date, use the cycle /usage last showed.
            var readings = readings
            for index in readings.indices where readings[index].resets == nil {
                readings[index].resets = plan.readings.first { $0.kind == readings[index].kind }?.resets
            }
            plan.hits = readings + plan.hits.filter { h in !readings.contains { $0.kind == h.kind } }
            plan.read(plan.readings.isEmpty ? readings : plan.readings)
            plans[agent] = plan
        }
    }

    static let planProbes = [
        // Opened in a terminal, every reading left a session of its own in Claude's /resume and a "/usage" in its
        // prompt history.
        PlanProbe(
            agent: Session.claudeAgent, command: "claude", every: 600, parse: LimitScreens.parseUsage,
            printArgs: ["-p", "/usage", "--no-session-persistence", "--strict-mcp-config"]),   // no MCP server starts for it
        // With any hook of the user's own, Grok asks "Do you trust the contents of this directory?" in every folder; this
        // run alone does without the question, and nothing is written to its trusted_folders.toml.
        PlanProbe(
            agent: "grok", command: "grok", every: 1800, ready: { $0.contains("Ctrl+x:shortcuts") },
            shown: { $0.contains("Weekly limit") && $0.contains("Resets") }, parse: LimitScreens.parseGrokUsage,
            env: ["GROK_FOLDER_TRUST": "0"]),
        // Its /usage typed in a terminal went into its prompt history every time. `usage --json` is its report for
        // scripts; an agy without it exits on the unknown word, since it takes a prompt only from -p or stdin.
        PlanProbe(
            agent: "antigravity", command: "agy", every: 1800, parse: { LimitScreens.parseAntigravityUsage($0) },
            printArgs: ["usage", "--json"], olderPrintArgs: ["-p", "/usage"]),
        // Trusts the folder for this process only, because the probe has no one to answer "Trust this folder?".
        PlanProbe(
            agent: "kimi", command: "kimi", every: 1800,
            ready: { $0.contains("│ >") || $0.contains("context:") },
            shown: { $0.contains("Plan usage") }, parse: LimitScreens.parseKimiUsage,
            env: ["KIMI_CODE_TRUST_WORKSPACE": "1"]),
        // Copilot shows "Plan ■■■■ 2% used 5 / 200 AIC". Its folder question is answered with Enter, which picks "1.
        // Yes" for this session only.
        PlanProbe(
            agent: "copilot", command: "copilot", every: 1800, ready: { $0.contains("/ commands") },
            shown: { $0.contains("Plan") && $0.contains("% used") }, parse: LimitScreens.parseCopilotUsage,
            answersTrust: true),
        PlanProbe(
            agent: "cursor", command: "cursor-agent", every: 1800, ready: { $0.contains("build anything") },
            shown: { $0.contains("Included") && $0.contains("% used") }, parse: LimitScreens.parseCursorUsage),
        // A ChatGPT plan used in oh-my-pi is its own login, which Codex's app server doesn't know. `--redact` keeps
        // the account's email and id out of what a failed probe saw (probe/omp.txt).
        PlanProbe(
            agent: "omp", command: "omp", every: 1800, parse: { LimitScreens.parseOmpUsage($0) },
            printArgs: ["usage", "--json", "--redact", "--provider", "openai-codex"])
    ]

    /// Settings › Show plan limits.
    var readsPlans: Bool {
        SettingKeys.readPlans.read(
            settings[SettingKeys.readPlans.key] ?? settings[SettingKeys.readClaudePlan.key])
    }

    /// How long after its last session an agent's limits are still read, because a probe is a whole run of the agent
    /// (an agent installed but unused cost a launch every half hour, up to a GB at once with the others).
    static let probeLately: TimeInterval = 14 * 86400

    /// Returns `readUsedLately`, read at most once an hour, because it reads every session in the store and the limits
    /// are asked for every 10 s. Limit: an agent first used in a while is probed up to an hour after its session
    /// starts.
    func usedLately(now: Date = Date()) -> Set<String> {
        if let known = usedLatelyRead.withLock({ $0 }), now.timeIntervalSince(known.at) < 3600 { return known.agents }
        let agents = readUsedLately(now: now)
        usedLatelyRead.withLock { $0 = (now, agents) }
        return agents
    }

    /// The agents with a session in the last `probeLately`. The store forgets an ended session a week after its end, so
    /// `probe/<agent>.used` keeps the date (its modification time, moved at most once a day).
    func readUsedLately(now: Date = Date()) -> Set<String> {
        guard let dir = probeDir.map(URL.init(fileURLWithPath:)) else { return [] }
        do {
            let inStore = Set(try store.sessions().compactMap(\.agent)), fm = FileManager.default
            return Set(
                Set(Self.planProbes.map(\.agent) + Self.openRouterAgents).filter { agent in
                    let mark = dir.appendingPathComponent("\(agent).used")
                    var at = fm.modified(mark.path)
                    if inStore.contains(agent), at.map({ $0 < now - 86400 }) ?? true {
                        fm.createFile(atPath: mark.path, contents: nil, attributes: [.modificationDate: now])
                        at = now
                    }
                    return at.map { $0 > now - Self.probeLately } ?? false
                })
        } catch {
            Log.session.error("couldn't tell which agents ran lately: \(error)")
            return []
        }
    }

    func refreshPlansIfStale(_ probes: [PlanProbe] = AgentUsage.planProbes) {
        guard readsPlans else { return }
        let used = usedLately()
        for probe in probes where used.contains(probe.agent) {
            let start: Bool = plans.withLock { plans in
                let plan = plans[probe.agent] ?? PlanState()
                guard !plan.running, plan.due(every: probe.every) else { return false }
                plans[probe.agent, default: PlanState()].running = true
                return true
            }
            guard start else { continue }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                let began = Date()
                var readings: [LimitScreens.Reading] = []
                if let path = LoginPath.find(probe.command) {
                    var screen = ""
                    if !probe.printArgs.isEmpty {
                        (readings, screen) = Self.printed(probe, path: path)
                    } else if let cwd = probeDir {
                        for argv in probeArgv(probe.agent, path) {
                            (readings, screen) = Self.probe(probe, argv: argv, cwd: cwd, open: openProbes)
                            if !readings.isEmpty { break }
                        }
                    }
                    // What a failed probe saw, for whoever fixes the parser when an agent changes its screen.
                    if readings.isEmpty {
                        Log.session.attempt("keeping what the \(probe.agent) probe saw") {
                            try Paths.ensure(root.appendingPathComponent("probe"))
                            try screen.write(
                                to: root.appendingPathComponent("probe/\(probe.agent).txt"), atomically: true,
                                encoding: .utf8)
                        }
                    }
                }
                plans.withLock { [readings] plans in
                    if !readings.isEmpty { plans[probe.agent]?.read(readings, began: began) }
                    // A failed probe retries in 2 minutes rather than waiting a whole round, then less often each time,
                    // because a probe that can't read this plan would otherwise run every 2 minutes for as long as Kelp
                    // is open.
                    let fails = readings.isEmpty ? (plans[probe.agent]?.fails ?? 0) + 1 : 0
                    plans[probe.agent]?.fails = fails
                    let wait = min(120 * pow(2, Double(fails - 1)), probe.every)
                    plans[probe.agent]?.at = fails > 0 ? Date().addingTimeInterval(wait - probe.every) : Date()
                    plans[probe.agent]?.running = false
                }
            }
        }
    }

    /// Runs `probe`'s print command (`path`), then its older one when that read nothing, and returns the readings with
    /// what was printed last.
    static func printed(
        _ probe: PlanProbe, path: String, search: String = LoginPath.value
    ) -> ([LimitScreens.Reading], String) {
        var readings: [LimitScreens.Reading] = [], screen = ""
        for args in [probe.printArgs, probe.olderPrintArgs] where !args.isEmpty && readings.isEmpty {
            screen = Subprocess.printed([path] + args, path: search, timeout: 30) ?? ""
            readings = probe.parse(screen)
        }
        return (readings, screen)
    }

    /// A probe costs what starting the agent costs (Claude: 7.5 s of CPU and 400 MB), so turns ending close together share one.
    static let planGap: TimeInterval = 300
    /// How often an agent nobody uses is read, just under the half hour after which the sidebar dims a reading.
    static let idleEvery: TimeInterval = 1500

    /// Hears every saved change of a session (`Sessions.said`). Its agent's plan is in use while it works, and is read
    /// again once its turn ended. A turn that ended before the last reading is in it, so a chat marked read, renamed or
    /// moved since asks for none.
    func heard(_ session: Session) {
        guard let agent = session.agent else { return }
        let working = session.status == .working
        let readAt =
            agent == Session.codexAgent
            ? codexLive.withLock { $0.at } : plans.withLock { $0[agent]?.readAt }
        let ended =
            [.done, .waiting].contains(session.status)
            && (session.statusAt ?? .distantPast) >= (readAt ?? .distantPast)
        plans.withLock {
            $0[agent]?.working = working   // whatever ended a turn: one stopped with Esc leaves the chat idle
            if working || ended { $0[agent, default: PlanState(working: working)].usedAt = Date() }
        }
        if ended { planUsed(agent) }
    }

    /// A turn just ended, so the agent's usage moved. Its plan is read half a minute from now instead of at the next
    /// round (up to 10 minutes late for Claude), and not within `planGap` of the last reading. The UI's next
    /// `usage.get` starts the read.
    func planUsed(_ agent: String) {
        if agent == Session.codexAgent {   // no gap here: its app server costs little to ask
            codexLive.withLock { $0.at = min($0.at, Date().addingTimeInterval(30 - Self.codexEvery)) }
        }
        guard let probe = Self.planProbes.first(where: { $0.agent == agent }) else { return }
        plans.withLock { plans in
            guard let plan = plans[agent], let at = plan.at, plan.fails == 0 else { return }   // a failing probe keeps to its own wait
            let due = max(Date().addingTimeInterval(30), (plan.readAt ?? .distantPast).addingTimeInterval(Self.planGap))
            plans[agent]?.at = min(at, due.addingTimeInterval(-probe.every))
        }
    }

    /// Kelp's own folder, with no agent config in it, where probes run. Nobody looks at this hidden copy, so no
    /// project's hooks or MCP servers may come in unseen. Each agent is told to trust the folder for the run (through
    /// Grok's and Kimi's environment, Copilot's Enter, and Cursor's --trust).
    private var probeDir: String? {
        let dir = root.appendingPathComponent("probe")
        return Log.session.attempt("making the usage probe's folder") { try Paths.ensure(dir) }.map { dir.path }
    }

    /// The probe's argv, which reuses one session so a reading leaves no session of its own in the agent's list
    /// (Copilot and Cursor kept one per reading). Kimi keeps none for a launch that only looked.
    private func probeArgv(_ agent: String, _ path: String) -> [[String]] {
        guard ["grok", "copilot", "cursor"].contains(agent) else { return [[path]] }
        let file = root.appendingPathComponent("probe/\(agent)-session")
        let id =
            String(contentsIfAny: file).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? UUID().uuidString.lowercased()
        Log.session.attempt("keeping the usage probe's session id") {
            try id.write(to: file, atomically: true, encoding: .utf8)
        }
        return switch agent {
        // Grok: resume, then the same id, then a fresh one if another probe still holds the lock ("already in use").
        case "grok":
            [
                [path, "--resume", id], [path, "--session-id", id],
                [path, "--session-id", UUID().uuidString.lowercased()]
            ]
        // Copilot resumes that session, or starts it under that id. No bare `copilot` follows, because each failed
        // reading left a session.
        case "copilot": [[path, "--session-id", id]]
        default: [[path, "--trust", "--resume", id], [path, "--trust"]]   // Cursor: an id it doesn't know becomes the new chat's
        }
    }

    static func probe(_ probe: PlanProbe, argv: [String], cwd: String, open: OpenProbes? = nil) -> (
        [LimitScreens.Reading], String
    ) {
        let screen = ScreenBuffer()
        let pty: PTY
        let env = ["PATH": LoginPath.value].merging(probe.env) { _, n in n }
        do { pty = try PTY(argv: argv, cwd: cwd, env: env, cols: 120, rows: 80) } catch {
            Log.session.error("the usage probe for \(argv.first ?? "", privacy: .public) didn't start: \(error)")
            return ([], "")
        }
        pty.onOutput = { screen.append($0) }
        pty.start()
        open?.add(pty)
        defer {
            open?.remove(pty)
            pty.terminate()
        }
        var trusted = false
        if probe.answersTrust {
            _ = screen.wait(15) { probe.ready($0) || StartupQuestion.trustAsked($0) }
            if !probe.ready(StatusDetector.stripANSI(screen.text)),
                StartupQuestion.trustAsked(StatusDetector.stripANSI(String(screen.text.suffix(3000))))
            {
                pty.write(Data("\r".utf8))
                trusted = true
            }
        }
        // Ready: the prompt is drawn and output went quiet (or it failed and said so).
        guard screen.wait(20, until: { (probe.ready($0) && screen.quietFor > 1) || $0.contains("Error:") }),
            probe.ready(StatusDetector.stripANSI(screen.text))
        else { return ([], StatusDetector.stripANSI(screen.text)) }
        // Nobody watches this copy: a question on screen (trust this folder? use the project's new MCP servers?) is left
        // unanswered and the probe gives up. Typing /usage and Enter there would pick its default, usually "Yes".
        let drawn = StatusDetector.stripANSI(String(screen.text.suffix(3000)))
        if !trusted, StartupQuestion.trustAsked(drawn) || StartupQuestion.menuOpen(drawn) { return ([], drawn) }
        // Tips that say "esc to dismiss" steal the first keystrokes; clear them before typing /usage.
        if drawn.localizedCaseInsensitiveContains("esc to dismiss") {
            pty.write(Data("\u{1B}".utf8))
            _ = screen.wait(5) {
                !StatusDetector.stripANSI($0).localizedCaseInsensitiveContains("esc to dismiss")
                    && screen.quietFor > 0.5
            }
        }
        pty.write(Data("/usage".utf8))
        Thread.sleep(forTimeInterval: 0.6)
        pty.write(Data("\r".utf8))
        // Wait until the screen has the numbers; don't insist on quiet — Claude/Antigravity keep refreshing while open.
        _ = screen.wait(25) { probe.shown($0) }
        _ = screen.wait(2) { _ in screen.quietFor > 1.0 }
        // Parse before Esc: many TUIs put /usage on an alt screen that Esc discards.
        let text = StatusDetector.stripANSI(screen.text).replacingOccurrences(of: "\r", with: "\n")
        let readings = probe.parse(text)
        pty.write(Data("\u{1B}".utf8))
        return (readings, text)
    }
}

/// The probes' terminals still open, ended along with the daemon (`Daemon.stop`, `handOver`). Their own `defer` never
/// runs after `exit`, and an agent left on a hung-up terminal lives on under launchd (Grok there spun a whole core for
/// a day).
final class OpenProbes: Sendable {
    private let ptys = OSAllocatedUnfairLock<[ObjectIdentifier: PTY]>(initialState: [:])
    func add(_ pty: PTY) { ptys.withLock { $0[ObjectIdentifier(pty)] = pty } }
    func remove(_ pty: PTY) { _ = ptys.withLock { $0.removeValue(forKey: ObjectIdentifier(pty)) } }
    /// Ends them all (SIGKILL after 2 s) and returns their pids, for `Sessions.waitGone`.
    func endAll() -> [pid_t] {
        ptys.withLock { all in
            defer { all = [:] }
            return Array(all.values)
        }.flatMap { $0.terminate() }
    }
}

/// Output collected from a probe's PTY.
final class ScreenBuffer: Sendable {
    private let state = OSAllocatedUnfairLock<(data: Data, last: Date)>(initialState: (Data(), Date()))
    func append(_ data: Data) {
        state.withLock {
            $0.data.append(data)
            $0.last = Date()
        }
    }
    // swiftlint:disable:next optional_data_string_conversion
    var text: String { String(decoding: state.withLock { $0 }.data, as: UTF8.self) }   // lossy on purpose: TUI output
    var quietFor: TimeInterval { Date().timeIntervalSince(state.withLock { $0 }.last) }
    func wait(_ seconds: TimeInterval, until ok: (String) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if ok(StatusDetector.stripANSI(text)) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }
}
