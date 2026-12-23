import Core
import Foundation

extension Main {
    /// Runs `session …`, `terminal …`, `wait`, `why` and `report`.
    static func sessions(_ cmd: String, _ sub: String?, _ c: RPCClient) async throws {
        switch (cmd, sub) {
        case ("session", "new"):
            try await newSession(c)
        case ("session", "list"), ("terminal", "list"):   // This workspace's, or every one's outside one.
            show(try await c.call(SessionList(worktreeId: has("--all") ? nil : try await worktreeHere(c)?.id)))
        case ("session", "read"):
            let id = try await session(c, args.first ?? "")
            show(try await c.call(SessionText(id: id, all: has("--all") ? true : nil)))
        case ("session", "stop"):   // Every one is found before any ends, so a wrong id stops none.
            guard !args.isEmpty else { misuse(cmd, nil) }
            var ids: [String] = []
            for target in args { ids.append(try await session(c, target)) }
            // As long as the user may take to answer Agents Overview's question.
            for id in ids { _ = try await c.call(SessionKill(id: id), timeout: GitHubPRMerge.timeout) }
        case ("wait", let target?):
            try await wait(c, target)
        case ("wait", nil):
            guard let how = flag("--children"), ["all", "any"].contains(how),
                let me = ProcessInfo.processInfo.environment["KELP_SESSION"]
            else {
                fail("wait --children all|any, inside an agent")
            }
            let kids = try await waitChildren(c, of: me, all: how == "all", timeout: flag("--timeout").map(duration))
            kids.forEach { print($0.id.prefix(8), $0.displayTitle, "·", $0.status.rawValue) }
        case ("why", let target?):
            let id = try await session(c, target)
            let why = try await c.call(SessionWhy(id: id)),
                trail = try await c.call(SessionTrail(id: id)).split(separator: "\n")
            guard why != nil || !trail.isEmpty else { fail("session \(id) isn't running") }
            print(why ?? "not running")
            trail.suffix(has("--all") ? trail.count : 30).forEach { print($0) }
        case ("report", let state?):   // Inside a session: what this program does, shown on its row and tab.
            guard let id = ProcessInfo.processInfo.environment["KELP_SESSION"] else {
                fail("report: run it inside a Kelp session")
            }
            let progress = flag("--progress").flatMap { Int($0) }, kind = flag("--kind"),
                msg = args.joined(separator: " ")
            _ = try await c.call(
                SessionReport(id: id, state: state, message: msg.isEmpty ? nil : msg, progress: progress, kind: kind))
        case ("terminal", "read"):
            let screen = has("--screen")   // first, so it isn't read as the session
            show(
                try await c.call(
                    SessionRead(
                        id: try await session(c, args.first ?? ""),
                        bytes: args.dropFirst().first.flatMap(Int.init) ?? 8192, screen: screen ? true : nil)))
        case ("terminal", "send"):
            let enter = !has("--no-enter")
            guard args.count >= 2 else { fail("terminal send <session> <text>") }
            let id = try await session(c, args[0])
            show(try await c.call(SessionSend(id: id, text: args.dropFirst().joined(separator: " "), enter: enter)))
        case ("terminal", "key"):   // Each key a write of its own, so an Esc isn't read with the next key as Alt.
            guard args.count >= 2 else { misuse(cmd, sub) }
            let keys = args.dropFirst().map { ($0, TerminalKeys.bytes($0)) }
            if let unknown = keys.first(where: { $0.1 == nil }) {
                misuse("no key “\(unknown.0)”", Usage(cmd)?.text ?? "")
            }
            let id = try await session(c, args[0])
            for (_, bytes) in keys {
                _ = try await c.call(SessionWrite(id: id, base64: Data((bytes ?? "").utf8).base64EncodedString()))
                try await Task.sleep(for: .milliseconds(50))
            }
        case ("session", "restart"):
            show(
                try .from(try await c.call(SessionRestart(id: try await session(c, args.first ?? "")))))
        case ("session", "rename"):
            _ = try await c.call(
                SessionRename(
                    id: try await session(c, args.first ?? ""),
                    title: args.dropFirst().joined(separator: " ")))
        case ("session", "handoff"):
            show(
                try .from(
                    try await c.call(
                        SessionHandoff(
                            id: try await session(c, args.first ?? ""), agent: flag("--agent")))))
        case ("terminal", "context"):
            show(try await c.call(SessionContext(id: try await session(c, args.first ?? ""))))
        default: misuse(cmd, sub)
        }
    }

    /// `session new`: an agent or a command in the workspace the folder is in (or `--worktree`), in that folder.
    static func newSession(_ c: RPCClient) async throws {
        // First, so a value such as `--arg --oss` isn't read as a flag of its own.
        let extra = all("--arg"), env = variables(all("--env"))
        let wait = has("--wait"), split = flag("--split"), outlive = has("--outlive")
        if let split, !["right", "down"].contains(split) {
            misuse("--split is right or down", Usage("session")?.text ?? "")
        }
        let effort = flag("--effort"), efforts = ["low", "medium", "high", "xhigh", "max"]
        if let effort, !efforts.contains(effort) {
            misuse("--effort is " + efforts.joined(separator: ", "), Usage("session")?.text ?? "")
        }
        var request = SessionCreate(
            agent: flag("--agent"), command: flag("--cmd"), model: flag("--model"), prompt: flag("--prompt"),
            title: flag("--title"))
        request.effort = effort
        (request.env, request.args) = (env.isEmpty ? nil : env, extra.isEmpty ? nil : extra)
        // Inside an agent, an agent it starts becomes its child, and a command goes on its line, split or not.
        // Agents keep asking for a split out of habit, and the line exists to spare a pane. The daemon ignores this
        // for anything else.
        if !outlive { request.parent = ProcessInfo.processInfo.environment["KELP_SESSION"] }
        // A session outside every workspace would run where no tab or sidebar row shows it.
        let worktree: Worktree
        if let ref = flag("--worktree") {
            let id = try await workspace(c, ref)
            guard let named = try await c.call(WorktreeList()).first(where: { $0.id == id }) else {
                fail("no workspace \(ref)")
            }
            worktree = named
        } else if let here = try await worktreeHere(c) {
            worktree = here
        } else {
            fail(
                "not inside a Kelp project: run it in a project's folder or pass --worktree <id> (see `kelp status`)"
            )
        }
        request.worktreeId = worktree.id
        // It runs in the folder it was asked from (`cd web && kelp session new --cmd "npm test"`), when that is
        // below the workspace's own; there the daemon picks the folder, as it does for an agent with no project.
        let here = FileManager.default.currentDirectoryPath
        if Paths.realNearest(here) != Paths.realNearest(worktree.path), Paths.inside(here, worktree.path) {
            request.cwd = here
        }
        let session = try await c.call(request), id = session.id
        // Open the session's tab beside yours. Without the app it runs all the same, and its row shows once the app
        // opens.
        if let split, session.startedBy == nil {
            _ = try? await IDE.open(
                "session:\(id)", split: split, cwd: FileManager.default.currentDirectoryPath, client: c)
        }
        guard wait else {
            show(try .from(session))
            return
        }
        print(id)   // For `kelp terminal read`, once it ends.
        exit(Int32(try await waitFor(c, id, timeout: nil) { $0.status == .exited }?.exitCode ?? 1))
    }

    /// `kelp wait <session>`: until the session stops working or reaches a --for state; prints which. A command that
    /// ended exits with its code.
    static func wait(_ c: RPCClient, _ target: String) async throws {
        let want = flag("--for").map { Set($0.split(separator: ",").map(String.init)) } ?? [],
            timeout = flag("--timeout").map(duration)
        let quiet = want.first { $0 == "quiet" || $0.hasPrefix("quiet=") }.map {
            duration($0.dropFirst(6).isEmpty ? "5" : String($0.dropFirst(6)))
        }
        let states = want.filter { $0 != "url" && $0 != "prompt" && !$0.hasPrefix("quiet") }
        let id = try await session(c, target)
        var reached: String?, tail: (text: String, since: Date)?
        guard
            let session = try await waitFor(
                c, id, timeout: timeout,
                until: { s in
                    if want.contains("url"),
                        let url = LocalURL.first(in: try await c.call(SessionRead(id: s.id, bytes: 65536)))
                    {
                        reached = url
                        return true
                    }
                    if want.contains("prompt") {
                        guard s.isTerminal, s.tmux == nil else {
                            fail("--for prompt: only a terminal on this Mac marks its prompt; try --for quiet=5s")
                        }
                        // A line sent is done once the shell's next prompt came back (`lineSent`), not before it
                        // started. Limit: a line typed ahead behind a running command ends at that command's prompt.
                        if s.lineSent != true, s.shellCommand.map({ $0.ended != nil }) ?? true {
                            reached = "prompt"
                            return true
                        }
                    }
                    if let quiet {
                        let text = try await c.call(SessionRead(id: s.id, bytes: 4096))
                        if text != tail?.text {
                            tail = (text, Date())
                        } else if let tail, Date().timeIntervalSince(tail.since) >= quiet {
                            reached = "quiet"
                            return true
                        }
                    }
                    return want.isEmpty ? s.status != .working : states.contains(s.status.rawValue)
                })
        else { fail("timed out", code: timedOut) }
        print(reached ?? session.status.rawValue)
        if reached == "prompt" { exit(Int32(session.shellCommand?.exit ?? 0)) }   // The command's exit code.
        if session.status == .exited { exit(Int32(session.exitCode ?? 0)) }
    }

    /// Checks the session twice a second until `done` returns true, or the session ended or was paused, because it
    /// can't change then. Returns nil when `timeout` ran out first.
    static func waitFor(
        _ client: RPCClient, _ id: String, timeout: TimeInterval?, until done: (Session) async throws -> Bool
    ) async throws -> Session? {
        let end = timeout.map { Date().addingTimeInterval($0) }
        while true {
            guard let session = try await client.call(SessionList()).first(where: { $0.id == id }) else {
                fail("no session \(id)")
            }
            if try await done(session) || session.status == .exited || session.status == .paused { return session }
            if let end, Date() > end { return nil }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Waits until all of this agent's working children have stopped, or with `all` false, until one of them has. It
    /// fails when there are none to wait for. Only children that haven't stopped yet count, so a report read earlier
    /// doesn't end the wait at once.
    static func waitChildren(_ client: RPCClient, of me: String, all: Bool, timeout: TimeInterval?) async throws
        -> [Session]
    {
        func stopped(_ session: Session) -> Bool { ![.working, .idle].contains(session.status) }
        func kids() async throws -> [Session] { try await client.call(SessionList()).filter { $0.parent == me } }
        let watched = Set(try await kids().filter { !stopped($0) }.map(\.id))
        guard !watched.isEmpty else { fail("no children working") }
        let end = timeout.map { Date().addingTimeInterval($0) }
        while true {
            let now = try await kids().filter { watched.contains($0.id) }
            let over = now.filter(stopped)
            if all ? over.count == now.count : !over.isEmpty || now.count < watched.count { return over }   // one closed has stopped too
            if let end, Date() > end { fail("timed out", code: timedOut) }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Converts "90", "30s", "10m" or "1h" into seconds.
    static func duration(_ text: String) -> TimeInterval {
        let unit = ["s": 1.0, "m": 60, "h": 3600][String(text.suffix(1))]
        guard let amount = Double(unit == nil ? text : String(text.dropLast())) else {
            fail("bad duration \(text): use 30s, 10m or 1h")
        }
        return amount * (unit ?? 1)
    }
}
