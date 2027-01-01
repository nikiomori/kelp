import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon

/// Every line gh logged, every test's: they run at once.
func ghLog() -> [String] {
    ((try? String(contentsOfFile: fakeGh.log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}

/// A stand-in for `gh` at the path KELP_GH names (TestSupportC): logs the folder it ran in and its arguments, answers
/// with canned JSON. Set up once, before anything asks for gh.
let fakeGh: (log: String, script: String) = {
    let log = tmp().appendingPathComponent("gh.log").path, script = ProcessInfo.processInfo.environment["KELP_GH"] ?? ""
    let body = """
        #!/bin/sh
        printf '%s\\t%s\\n' "$(pwd -P)" "$*" >> '\(log)'
        [ -n "$GH_REPO" ] && echo "GH_REPO=$GH_REPO in $(pwd -P): $*" >> '\(log)'
        [ -n "$GH_CONFIG_DIR" ] && echo "GH_CONFIG_DIR=$GH_CONFIG_DIR in $(pwd -P): $*" >> '\(log)'
        own="$(pwd -P)/.gh-says/$1-$2"   # a test's own answers, in its workspace
        [ -f "$own" ] && { cat "$own"; [ -f "$own-then" ] && mv "$own-then" "$own"; exit 0; }
        [ -f "$own-fails" ] && { cat "$own-fails" >&2; exit 1; }
        case "$1 $2" in
          "pr list") case "$*" in *"--head gh/down"*) echo "error connecting to api.github.com" >&2; exit 1;; esac
                     echo '[{"author":{"login":"ada"},"headRefName":"feat/x","isDraft":false,"number":7,"reviewDecision":"APPROVED","state":"OPEN","title":"Add login","url":"https://github.com/o/r/pull/7","createdAt":"2100-01-01T00:00:00Z","statusCheckRollup":[]}]';;
          "issue list") echo '[{"assignees":[{"login":"ada"}],"body":"Steps","labels":[{"name":"bug"}],"number":3,"state":"OPEN","title":"Crash","url":"https://github.com/o/r/issues/3"}]';;
          "pr checks") if [ "$3" = "404" ]; then echo "no checks reported on the 'x' branch" >&2; exit 1; fi
                       echo '[{"bucket":"fail","link":"https://github.com/o/r/actions/runs/99/job/1","name":"test","state":"FAILURE","workflow":"CI"}]';;
          "run view") case "$*" in
                        *"--json jobs"*) echo '{"jobs":[{"databaseId":5,"name":"build","status":"completed","conclusion":"failure","url":"https://github.com/o/r/actions/runs/99/job/5",\
        "steps":[{"name":"Compile","status":"completed","conclusion":"failure"}]}]}';;
                        *"--job"*"--log-failed"*) printf 'build\\tCompile\\t2026-10-20T10:00:00Z error: boom\\n';;
                        *) printf 'step 1\\nstep 2 failed\\n';;
                      esac;;
          "run list") echo '[{"databaseId":99,"displayTitle":"Add login","workflowName":"CI","status":"completed","conclusion":"failure","event":"push","url":"https://github.com/o/r/actions/runs/99","createdAt":"2026-10-20T10:00:00Z"}]';;
          "run rerun"|"run cancel"|"workflow run") ;;
          "pr merge") case "$*" in *"--match-head-commit old"*) echo "GraphQL: Head branch was modified. Review and try the merge again." >&2; exit 1;; esac;;
          "pr create") echo "Creating pull request"; echo "https://github.com/o/r/pull/8";;
          "repo view") echo '{"owner":{"id":"O_1","login":"acme"}}';;
          "project list") echo '{"projects":[{"closed":false,"id":"PVT_1","number":3,"owner":{"login":"acme"},"title":"Roadmap","url":"https://github.com/orgs/acme/projects/3"}],"totalCount":1}';;
          "project item-list") echo '{"items":[{"content":{"type":"Issue","url":"https://github.com/acme/r/issues/5"},"id":"I1","status":"In Progress","title":"Login"},\
        {"content":{"type":"DraftIssue"},"id":"I2","title":"Idea"}],"totalCount":2}';;
          "pr view") case "$*" in
                       "pr view 8 "*baseRefName*|"pr view 9 "*baseRefName*)
                         [ "$3" = 9 ] && draft=true || draft=false
                         echo '{"author":{"login":"ada"},"headRefName":"mail","headRefOid":"abc","isDraft":'$draft',"number":'$3',"state":"OPEN",\
        "title":"Order emails","url":"https://github.com/o/r/pull/8","body":"","baseRefName":"main","files":[],"comments":[],"reviews":[],\
        "statusCheckRollup":[{"name":"lint","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"test","status":"COMPLETED","conclusion":"FAILURE"}]}';;
                       *baseRefName*) echo '{"author":{"login":"ada"},"headRefName":"feat/x","headRefOid":"abc","isDraft":false,\
        "number":7,"state":"OPEN","title":"Add login","url":"https://github.com/o/r/pull/7","body":"Adds it","baseRefName":"main","createdAt":"2100-01-01T00:00:00Z",\
        "files":[{"path":"a.swift","additions":3,"deletions":1}],\
        "comments":[{"author":{"login":"bob"},"body":"Nice","createdAt":"2026-10-20T10:00:00Z"}],"reviews":[]}';;
                       *) echo '{"reviews":[{"id":"R1","author":{"login":"bob"},"body":"Please rename","state":"CHANGES_REQUESTED"}]}';;
                     esac;;
          "issue view") echo '{"assignees":[],"body":"Steps","labels":[],"number":3,"state":"OPEN","title":"Crash",\
        "url":"https://github.com/o/r/issues/3","author":{"login":"amy"},\
        "comments":[{"author":{"login":"ada"},"body":"Seen it","createdAt":"2026-10-21T10:00:00Z"}]}';;
          "api --paginate") echo '[[{"path":"a.swift","line":3,"original_line":3,"body":"nit","user":{"login":"amy"},"html_url":"https://github.com/o/r/pull/7#r1"}]]';;
          "api user") case "$GH_CONFIG_DIR" in */profiles/*) echo work-ada;; *) echo ada;; esac;;
          "api user/orgs") printf 'acme-labs\nacme-tools\n';;
          "repo create") case "$3" in */taken) echo "GraphQL: Name already exists on this account (createRepository)" >&2; exit 1;; esac
                         git -C "$6" remote add origin "https://github.com/$3.git" && echo "https://github.com/$3";;
          *) echo "unexpected: $*" >&2; exit 1;;
        esac
        """
    try? body.write(toFile: script, atomically: true, encoding: .utf8)
    chmod(script, 0o755)
    return (log, script)
}()

/// What gh was asked in `r`'s folders (its repository and its workspaces), not another test's.
func calls(_ r: World) -> [String] { calls(in: [r.repo.path, r.root.path]) }

func calls(in folders: [String]) -> [String] {
    let mine = folders.compactMap { path in
        realpath(path, nil).map { real in
            defer { free(real) }
            return String(cString: real) + "/"
        }
    }
    return ghLog().compactMap { line in
        let parts = line.split(separator: "\t", maxSplits: 1)
        guard parts.count == 2, mine.contains(where: { (parts[0] + "/").hasPrefix($0) }) else { return nil }
        return String(parts[1])
    }
}

/// A remote project on a stand-in host (`localSSH`: the host is this Mac, touched before the daemon starts), its
/// workspace, and its folder there.
func remoteProject(_ c: RPCClient, host: String = "box") async throws -> (
    repo: Repo, workspace: Worktree, there: String
) {
    _ = localSSH
    let there = try makeRepo()
    let repo: Repo = try await c.call(
        "repo.addRemote", .obj(["host": .string(host), "path": .string(there)]), as: Repo.self)
    let workspace = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    return (repo, workspace, there)
}

/// A host's `kelp browser`, end to end but for ssh: the sh script that goes to the host (`HostKelp.shim`) talks to
/// the session's socket here, as the forwarded socket would bring it, and kelpd answers as the agent's session.
/// The stand-in ssh (`localSSH`) runs what goes to the host on this Mac and logs what goes to the connection (`-O`).
struct HostPage {
    let home = tmp(), session: String
    let browser: HostBrowser, remote: RemoteHost
    /// What kelpd was asked, with the page it told (`HostBrowser.page`), and what it answers.
    let asked = OSAllocatedUnfairLock<[(method: any Answered, page: JSONValue?)]>(initialState: [])

    init(answer: @escaping @Sendable (any Answered) throws -> JSONValue) throws {
        let remotes = Remotes(home: home, ssh: localSSH)
        try FileManager.default.createDirectory(atPath: remotes.controlDir, withIntermediateDirectories: true)
        remote = remotes.host("box", path: Paths.real(home.path) ?? home.path)   // as the host's shell says it
        let store = try Store()   // the session, whose workspace its page opens in
        session = try store.save(
            Session(worktreeId: "w1", cwd: home.path, command: "claude", agent: "claude", argv: [])
        ).id
        browser = HostBrowser(root: home, remotes: remotes, forwards: Forwards(store: store), store: store)
        let asked = asked
        browser.answer.withLock {
            $0 = { _, method in
                asked.withLock { $0.append((method, HostBrowser.page)) }
                return try answer(method)
            }
        }
        try browser.listen(session, remote: remote, dir: "")
    }

    /// Runs `kelp <words>` on the "host" in `cwd`, with `stdin`, as the agent's Bash tool would.
    func kelp(_ words: [String], stdin: String? = nil, cwd: URL? = nil, socket: String? = nil) async throws -> (
        status: Int32, out: String, err: String
    ) {
        // The source of `HostKelp.shim`: the sanitized run in CI can't see Core's resource bundle.
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Core/Resources/kelp-on-host.sh")
        let sh = FileManager.default.isExecutableFile(atPath: "/bin/dash") ? "/bin/dash" : "/bin/sh"   // as on Linux
        var env = ProcessInfo.processInfo.environment
        env["KELP_SOCKET"] = socket ?? browser.macSocket(session)
        let run = try await Subprocess.run(
            [sh, script.path] + words, cwd: (cwd ?? home).path, env: env, stdin: stdin.map { Data($0.utf8) },
            timeLimit: 30 * testSlowness)
        return (run.status, String(decoding: run.stdout, as: UTF8.self), String(decoding: run.stderr, as: UTF8.self))
    }
}

/// What `gh` answers in `folder`, for one of its commands ("pr-view").
func says(_ what: String, _ answer: String, in folder: String) throws {
    let says = URL(fileURLWithPath: folder).appendingPathComponent(".gh-says")
    try FileManager.default.createDirectory(at: says, withIntermediateDirectories: true)
    try answer.write(to: says.appendingPathComponent(what), atomically: true, encoding: .utf8)
}

func pull(_ state: String, made: String = "2100-01-01T00:00:00Z", head: String = "abc") -> String {
    """
    {"author":{"login":"ada"},"headRefName":"split","headRefOid":"\(head)","isDraft":false,"number":12,
    "state":"\(state)","title":"Split","url":"https://github.com/o/r/pull/12","body":"","baseRefName":"main",
    "mergeStateStatus":"CLEAN","statusCheckRollup":[],"createdAt":"\(made)"}
    """
}

/// Real tmux, on a server of the tests' own (TMUX_TMPDIR is the test folder): the user's sessions are never seen.
/// The tests share that server, so each ends only its own session, and one more stays while this process runs: tmux's
/// server quits with its last session, and one that another test starts just then fails ("server exited unexpectedly").
let tmux: String? = {
    guard let tmux = LoginPath.find("tmux") else { return nil }
    let stay = ["/bin/sh", "-c", "while kill -0 \(getpid()); do sleep 1; done"]
    _ = try? Subprocess.run(
        [tmux, "new-session", "-d", "-s", "stays"] + stay, cwd: "/", env: ProcessInfo.processInfo.environment,
        timeLimit: 10)
    return tmux
}()
