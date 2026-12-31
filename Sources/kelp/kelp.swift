import Core
import Foundation

// kelp: every action in the UI is available here too, so agents can drive the app (`usage` lists them).

// Internal: the daemon starts agents through this so the PTY becomes their controlling terminal
// (posix_spawn can't do TIOCSCTTY). Without it no SIGWINCH reaches them and resizes are ignored.
func ctty() -> Never {
    _ = ioctl(0, TIOCSCTTY, 0)
    become(Array(CommandLine.arguments.dropFirst(2)))
}

/// Runs `argv` in this process's place. It inherits the signals this thread blocks, and a thread of Swift's pool blocks
/// most: the agent would hear no ⌃Z and no resize.
func become(_ argv: [String]) -> Never {
    var none = sigset_t()
    sigemptyset(&none)
    pthread_sigmask(SIG_SETMASK, &none, nil)
    let cargs = argv.map { strdup($0) } + [nil]
    execvp(argv[0], cargs)
    FileHandle.standardError.write(Data("kelp: \(argv[0]): \(String(cString: strerror(errno)))\n".utf8))
    exit(127)
}

/// What `wait` exits with when its --timeout runs out, as `timeout(1)` does: a script tells it from a failed command.
let timedOut: Int32 = 124

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

nonisolated(unsafe) var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> String? { args.take(after: name) }
/// Every value of a flag given more than once (`--env A=1 --env B=2`).
func all(_ name: String) -> [String] { args.takeAll(after: name) }
/// `NAME=value` pairs as variables. A value may be empty (`ANTHROPIC_API_KEY=`); a pair without `=` stops the command.
func variables(_ pairs: [String]) -> [String: String] {
    Dictionary(
        pairs.map { pair in
            guard let eq = pair.firstIndex(of: "="), eq != pair.startIndex else {
                fail("--env takes NAME=value, not \(pair)")
            }
            return (String(pair[..<eq]), String(pair[pair.index(after: eq)...]))
        }
    ) { $1 }
}
func has(_ name: String) -> Bool { args.take(name) }

/// Runs a program in this terminal and returns how it ended, 0 for well. This doesn't use `Process`, because it starts
/// a process group of its own, which can't read this terminal and isn't stopped with this command.
func runHere(_ words: [String]) -> Int32 {
    let argv = words.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0, status: Int32 = 0
    let failed = posix_spawnp(&pid, words[0], nil, nil, argv, environ)
    guard failed == 0 else { return failed }
    while waitpid(pid, &status, 0) == -1 { guard errno == EINTR else { return -1 } }
    return status
}

/// Returns the daemon binary beside this binary, wherever it was started from. argv[0] is a bare "kelp" when it came
/// off the PATH (Homebrew's link), so the path is resolved instead.
func daemonBinary() -> String {
    let me = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    return me.deletingLastPathComponent().appendingPathComponent("kelpd").path
}

func connect() throws -> RPCClient {
    if let client = try? RPCClient(socket: Paths.socket.path) { return client }
    // Start the daemon on demand.
    let process = Process()
    process.executableURL = URL(fileURLWithPath: daemonBinary())
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch {
        throw RPCError.internalError(
            "couldn't start the Kelp daemon (\(daemonBinary())): \(error.localizedDescription)")
    }
    for _ in 0..<50 {
        usleep(100_000)
        if let client = try? RPCClient(socket: Paths.socket.path) { return client }
    }
    throw RPCError.internalError("cannot reach the Kelp daemon at \(Paths.socket.path)")
}

/// JSON as kelp prints it: on one line when it isn't for a terminal (an agent's call), where layout only costs tokens.
func jsonEncoder() -> JSONEncoder {
    let encoder = JSONEncoder.pretty
    if isatty(STDOUT_FILENO) == 0 { encoder.outputFormatting.remove(.prettyPrinted) }
    return encoder
}

/// Prints a result: text as it is, anything else as JSON.
func show(_ value: JSONValue) {
    if case .string(let text) = value {
        print(text)
    } else if value != .null, let data = try? jsonEncoder().encode(value),
        let text = String(bytes: data, encoding: .utf8)
    {
        print(text)
    }
}
/// Prints a typed result as the JSON it came as.
func show<T: Encodable>(_ value: T) { show((try? JSONValue.from(value)) ?? .null) }

/// Reads a CLI value as JSON when it parses (3, true, [1], "x"), or else as the text itself.
func jsonOrText(_ text: String) -> JSONValue {
    (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .string(text)
}

/// Returns the workspace the current directory is in. When several share the folder, it is the agent's own workspace
/// (KELP_SESSION).
func currentWorktree(_ client: RPCClient) async throws -> Worktree {
    guard let worktree = try await worktreeHere(client) else {
        throw RPCError.invalidParams("not inside a kelp worktree")
    }
    return worktree
}
/// Returns nil outside every workspace, for a command that has somewhere else to go then. A daemon that didn't answer
/// is an error.
func worktreeHere(_ c: RPCClient) async throws -> Worktree? {
    let all = try await c.call(WorktreeList()), own = try await IDE.ownWorkspace(client: c)
    // A chat started outside its workspace's folder (a remote project's commit agent, which runs here) still belongs
    // to that workspace.
    return IDE.workspace(cwd: FileManager.default.currentDirectoryPath, among: all, own: own)
        ?? all.first { $0.id == own }
}
func currentWorktreeID(_ client: RPCClient) async throws -> String { try await currentWorktree(client).id }
func currentRepoID(_ client: RPCClient) async throws -> String {
    if let repo = flag("--repo") { return repo }
    let cwd = FileManager.default.currentDirectoryPath
    // Take the nearest project, so for a project inside another (~/code/app in ~/code), the inner one wins.
    if let id = try await client.call(RepoList()).filter({ Paths.inside(cwd, $0.path) }).max(by: {
        $0.path.count < $1.path.count
    })?.id {
        return id
    }
    if let id = try await worktreeHere(client)?.repoId { return id }
    fail("no repo here; pass --repo <id> or run `kelp repo add`")
}

/// Waits for the answer to a permission question, or to an agent's own, and prints it as its hook's decision. So Allow
/// or Deny given in Kelp needs no keys typed into the menu, which stays on screen meanwhile (Claude Code shows it while
/// its hook runs). `--no-answer` leaves this out for an agent that shows its menu only after the hook (Codex), which is
/// answered in that menu. One that opens its menu after `--told`'s line (`Hooks.extensionJS`) lets Kelp know first.
func printDecision(on payload: JSONValue?, of hook: SessionHook) async throws {
    if args.contains("--told") { FileHandle.standardOutput.write(Data("\n".utf8)) }
    guard hook.hookName == "PermissionRequest", !args.contains("--no-answer"),
        let answer = try await connect().call(SessionPermissionWait(id: hook.id, at: hook.at))
    else { return }
    let decision = try SessionPermissionWait.decision(
        answer, offers: payload?["permission_suggestions"]?.array, tool: payload?["tool_name"]?.string,
        input: payload?["tool_input"])
    print(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":"# + decision + "}}")
}

@main struct Main {
    static func main() async {
        if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "__ctty" { ctty() }
        // Before SIGPIPE is ignored, which the agent would inherit.
        if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "__agent" { await typedAgent() }
        signal(SIGPIPE, SIG_IGN)
        guard !args.isEmpty else {
            print(usage)
            return
        }
        let cmd = args.removeFirst()
        do {
            switch cmd {
            case "--help", "-h", "help": return print(usage)
            case "--version": return try await version()
            case "hook": break   // Called by agents' hooks with what they pass.
            default: vet(cmd)
            }
            switch cmd {
            case "attach":
                let detachKey = has("--detach")
                guard let id = args.first else { fail("kelp attach <session>") }
                Attach.run(id, detachKey: detachKey)
            case "schema":   // No daemon needed, because the file ships with this binary.
                guard let file = Paths.resource("rpc", "json") else { fail("this build has no schema") }
                print(
                    has("--openrpc")
                        ? file
                        : RPCSchema.text(try JSONDecoder().decode(JSONValue.self, from: Data(file.utf8)), args.first))
            case "ext" where ["types", "check"].contains(args.first ?? ""):   // No daemon: these read files.
                if args.first == "types" {
                    print(ExtBridge.declarations)
                    break
                }
                let folder = URL(fileURLWithPath: args.dropFirst().first ?? ".").standardizedFileURL
                let found = ExtCheck.problems(in: folder)
                guard !found.isEmpty else {
                    print("OK: \(folder.path)")
                    break
                }
                found.forEach { print($0) }
                exit(1)
            case "hook":   // Inside an agent session: report the status to the daemon.
                guard let id = ProcessInfo.processInfo.environment["KELP_SESSION"], let ev = args.first else {
                    fail("hook: needs KELP_SESSION and an event")
                }
                var hook = SessionHook(id: id, event: ev, at: SessionHook.time())
                var hookPayload: JSONValue?
                // Claude Code hooks pass a JSON payload on stdin (session id, transcript path).
                if isatty(0) == 0, let data = try? FileHandle.standardInput.readToEnd(),
                    let said = try? JSONDecoder().decode(JSONValue.self, from: data)
                {
                    // A question that only the agent's terminal can show is told by the terminal alone.
                    guard let payload = AskForm.translated(SessionHook.inClaudesWords(said)) else { return }
                    hookPayload = payload
                    hook.hookName = payload["hook_event_name"]?.string
                    hook.agentId = payload["agent_id"]?.string
                    hook.agentType = payload["agent_type"]?.string
                    // Codex tells what a subagent is there for as that one's own prompt.
                    let prompt = hook.agentId == nil ? nil : payload["prompt"]?.string
                    hook.agentTask =
                        payload["agent_task"]?.string
                        ?? prompt?.split(whereSeparator: \.isNewline).first.map { String($0.prefix(300)) }
                    hook.transcript = payload["transcript_path"]?.string
                    hook.cwd = payload["cwd"]?.string   // Where the agent works now, maybe its own worktree.
                    hook.trigger = payload["trigger"]?.string   // PreCompact: manual (/compact) or auto
                    hook.backgroundTasks = payload["background_tasks"]?.array   // Stop: subagents still running.
                    hook.sessionCrons = payload["session_crons"]?.array   // Stop: timers that will wake the agent.
                    // A Bash command started or ended.
                    if ev == "command" {
                        hook.command = AgentCommand(hook: payload)
                        hook.step = SessionStep(hook: payload)
                        hook.plan = SessionPlan(hook: payload)
                    }
                    hook.notification = SessionHook.notification(of: payload)
                    hook.goal = SessionHook.goal(of: payload)
                    hook.endedTasks = SessionHook.endedTasks(of: payload)
                    hook.endedExits = SessionHook.endedExits(of: payload)
                    hook.edited = SessionHook.edited(of: payload)
                    hook.page = SessionHook.page(of: payload)
                    hook.words = SessionHook.Words(hook: payload)
                    if hook.hookName == "Stop" { hook.reply = payload["last_assistant_message"]?.string }
                }
                try await hook.send(socket: ProcessInfo.processInfo.environment["KELP_SOCKET"] ?? Paths.socket.path)
                if let name = hook.hookName, hook.agentId == nil, SessionGiven.hooks.contains(name) {
                    do {
                        let words = try await connect().call(SessionGiven(id: id))
                        if let words { print(try SessionGiven.answer(words, to: name)) }
                    } catch {   // the prompt goes on without them
                        FileHandle.standardError.write(Data("kelp: the project's pages weren't read: \(error)\n".utf8))
                    }
                }
                try await printDecision(on: hookPayload, of: hook)
                if ev == "command", let payload = hookPayload, let uploaded = Artifacts.uploaded(hook: payload) {
                    await keepUploads(
                        uploaded, cwd: payload["cwd"]?.string ?? FileManager.default.currentDirectoryPath, session: id)
                }
                if ev == "command", let payload = hookPayload, let page = Artifacts.published(hook: payload) {
                    await notePublished(
                        page, cwd: payload["cwd"]?.string ?? FileManager.default.currentDirectoryPath, session: id,
                        serviceId: Artifacts.serviceId(hook: payload))
                }
            default:
                let client = try connect()
                if let token = ProcessInfo.processInfo.environment[ClientAuth.variable], !token.isEmpty {
                    _ = try await client.call(ClientAuth(token: token))
                }
                try await run(cmd, client)
            }
        } catch let rpcError as RPCError { fail("error: \(rpcError.message)") } catch { fail("error: \(error)") }
    }

    static func run(_ cmd: String, _ client: RPCClient) async throws {
        let sub = args.first.flatMap { $0.hasPrefix("-") ? nil : $0 }
        if sub != nil { args.removeFirst() }
        switch cmd {
        case "status", "repo", "worktree": try await projects(cmd, sub, client)
        case "session", "terminal", "wait", "why", "report": try await sessions(cmd, sub, client)
        case "agents": try await agents(client)
        case "events": try await events(client)
        case "usage": try await usageLimits(client)
        case "diff", "commit", "merge", "push", "comment": try await git(cmd, sub, client)
        case "github", "linear": try await forge(cmd, sub, client)
        case "settings", "ui", "run": try await settingsAndUI(cmd, sub, client)
        case "call": try await call(sub, client)
        case "ext": try await ext(sub, client)
        case "open": try await open(sub, client)
        case "edit": try await edit(sub, client)
        case "shot": try await shot(sub, client)
        case "browser": try await browser(sub, client)
        case "routine": try await routines(sub, client)
        case "client": try await clients(sub, client)
        case "artifact": try await artifacts(sub, client)
        case "task": try await tasks(sub, client)
        case "tree": try await trees(sub, client)
        case "vm": try await vm(sub, client)
        case "db": try await db(sub, client)
        case "mcp": try await addons(.server, sub, client)
        case "skill": try await addons(.skill, sub, client)
        default: misuse(cmd, sub)
        }
    }

    /// Returns a session's full id, given the id, its title (`kelp wait tests`, any case) or a unique prefix of its id
    /// (as `kelp status` prints it), or the chat's link (`ChatLink`). A title is looked for first among the running
    /// sessions of the caller's workspace, then among all; one several have there is one to name by id, and they are
    /// listed. Never a position, which changes under you.
    static func session(_ client: RPCClient, _ target: String) async throws -> String {
        guard !target.isEmpty else { fail("id required") }
        let all = try await client.call(SessionList()), link = ChatLink.target(target)
        let linked = link.map { start in all.filter { $0.goes(by: start) } } ?? [], target = link ?? target
        if linked.count == 1 { return linked[0].id }
        func row(_ id: String) -> String {
            all.first { $0.id == id }.map { "\($0.displayTitle) · \($0.status.rawValue)" } ?? ""
        }
        if all.contains(where: { $0.id == target }) { return target }
        let titled = all.filter { $0.title.caseInsensitiveCompare(target) == .orderedSame }
        if titled.count == 1 { return titled[0].id }
        if titled.count > 1 {
            let here = try await worktreeHere(client)?.id
            let near = titled.filter { here != nil && $0.worktreeId == here && $0.status != .exited }
            if near.count == 1 { return near[0].id }
            notFound(
                "“\(target)” is the title of more than one session", titled.map { "\($0.id.prefix(8))  \(row($0.id))" })
        }
        return unique(target, among: all.map(\.id), "session", row: row)
    }

    /// Returns a workspace's full id, given the id or a unique prefix of it.
    static func workspace(_ client: RPCClient, _ prefix: String) async throws -> String {
        guard !prefix.isEmpty else { fail("id required") }
        let all = try await client.call(WorktreeList())
        return unique(prefix, among: all.map(\.id), "workspace") { id in all.first { $0.id == id }?.branch ?? "" }
    }
}
