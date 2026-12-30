import Agents
import Core
import Foundation
import GitKit
import Testing
import os

@testable import Daemon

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
/// Every line gh logged, every test's: they run at once.
private func ghLog() -> [String] {
    ((try? String(contentsOfFile: fakeGh.log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}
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

private func rig() async throws -> World {
    _ = fakeGh
    return try await world()
}

/// What one call to gh gives, read by the daemon: a repository's pull requests, a PR's checks (none is an empty list, not
/// an error), a failed run's log, its review comments merged with the inline ones, who is signed in (gh's and glab's),
/// a plain repository's forge, and its owner's project boards with their items. One daemon for all: each is one call
/// against the stand-in.
@Test func eachReadComesFromOneGhCall() async throws {
    _ = fakeGlab
    let r = try await rig()
    defer { r.d.stop() }
    let repo: JSONValue = .string(r.repo.id)
    let prs = try await r.c.call("github.prs", .obj(["repoId": repo])).array ?? []
    #expect(
        prs.count == 1 && prs[0]["number"]?.int == 7 && prs[0]["author"]?.string == "ada"
            && prs[0]["reviewDecision"]?.string == "APPROVED")
    #expect(calls(r).contains { $0.hasPrefix("pr list") && $0.contains("--json") })
    let checks = try await r.c.call("github.checks", .obj(["repoId": repo, "pr": 7])).array ?? []
    #expect(checks.first?["runId"]?.int == 99 && checks.first?["bucket"]?.string == "fail")
    #expect(try await r.c.call("github.checks", .obj(["repoId": repo, "pr": 404])).array?.isEmpty == true)
    let log = try await r.c.call("github.failedLog", .obj(["repoId": repo, "runId": 99])).string ?? ""
    #expect(log.contains("step 2 failed") && calls(r).contains("run view 99 --log-failed"))
    let comments = try await r.c.call("github.reviewComments", .obj(["repoId": repo, "pr": 7])).array ?? []
    #expect(comments.compactMap { $0["author"]?.string }.sorted() == ["amy", "bob"])
    #expect(comments.first { $0["author"]?.string == "amy" }?["path"]?.string == "a.swift")
    let gh = try await r.c.call("github.status")
    #expect(gh["installed"]?.bool == true && gh["user"]?.string == "ada")
    let glab = try await r.c.call(GitLabStatus())
    #expect(glab.installed && glab.user == "ada on gitlab.example.com")
    #expect(try await r.c.call("github.forge", .obj(["repoId": repo])).string == "github")
    let projects = try await r.c.call("github.projects", .obj(["repoId": repo])).array ?? []
    #expect(projects.first?["number"]?.int == 3 && projects.first?["title"]?.string == "Roadmap")
    #expect(calls(r).contains { $0.hasPrefix("project list --owner acme") })   // the owner comes from the repo
    let items = try await r.c.call("github.projectItems", .obj(["owner": "acme", "number": 3])).array ?? []
    #expect(items.map { $0["title"]?.string } == ["Login", "Idea"] && items.first?["status"]?.string == "In Progress")
    // Asked by owner, in no project's folder: the only test that asks for a board's items.
    #expect(ghLog().contains { $0.contains("\tproject item-list 3 --owner acme") })
    // The owner is required.
    await #expect(throws: (any Error).self) { _ = try await r.c.call("github.projectItems", .obj([:])) }
}

/// The list and a pull request's own page both name the agent whose chat made its branch.
@Test func aPullRequestNamesTheAgentOfItsChat() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    #expect(try await r.c.call(GitHubPRs(repoId: r.repo.id)).map(\.agent) == [nil])
    let folder = try await workspace(r, "feat/x")
    try r.d.store.save(Session(worktreeId: folder.id, cwd: folder.path, command: "claude", agent: "claude"))
    #expect(try await r.c.call(GitHubPRs(repoId: r.repo.id)).map(\.agent) == ["claude"])
    #expect(try await r.c.call(GitHubPRView(repoId: r.repo.id, pr: 7)).pr.agent == "claude")
}

/// A project of a Kelp profile reaches GitHub with the profile's own gh login (GH_CONFIG_DIR), and Settings asks gh who
/// is signed in there. A project of the default profile, and the default profile's login, are gh's own.
@Test func aProfilesProjectUsesItsOwnGhLogin() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let work = Profile(name: "Work")
    _ = try await r.c.call(SettingsSet(key: SettingKeys.kelpProfiles.key, value: .array([try JSONValue.from(work)])))
    let dir = try #require(Profile.ghConfigDir(work.id, home: r.root))
    func asked() -> Bool { ghLog().contains { $0.hasPrefix("GH_CONFIG_DIR=\(dir) in ") && $0.contains("pr list") } }
    _ = try await r.c.call(GitHubPRs(repoId: r.repo.id))
    #expect(!asked())
    _ = try await r.c.call(RepoSetProfile(id: r.repo.id, profile: work.id))
    _ = try await r.c.call(GitHubPRs(repoId: r.repo.id))
    #expect(asked())
    #expect(try await r.c.call(ProfileGitHub(profile: work.id)).user == "work-ada")
    #expect(try await r.c.call(ProfileGitHub(profile: Profile.defaultId)).user == "ada")
}

/// A PR's and an issue's own tab: what they say, what the PR changes, and the conversation. Their lists ask for what
/// the filter says: issues for everyone's unless told "mine".
@Test func aPullRequestAndAnIssueAreReadWhole() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let pr = try await r.c.call(GitHubPRView(repoId: r.repo.id, pr: 7))
    #expect(pr.body == "Adds it" && pr.baseRefName == "main" && pr.files.first?.additions == 3)
    #expect(pr.comments.map(\.author) == ["bob"] && pr.pr.number == 7)
    #expect(calls(r).contains { $0.hasPrefix("pr view 7") && $0.contains("files") })
    let issue = try await r.c.call(GitHubIssueView(repoId: r.repo.id, issue: 3))
    #expect(issue.issue.author == "amy" && issue.comments.first?.body == "Seen it")
    _ = try await r.c.call("github.prs", .obj(["repoId": .string(r.repo.id), "filter": "closed"]))
    #expect(calls(r).contains { $0.hasPrefix("pr list") && $0.contains("--state closed") })
    _ = try await r.c.call(GitHubPRs(repoId: r.repo.id, filter: .reviewRequested))
    #expect(calls(r).contains { $0.hasPrefix("pr list") && $0.contains("review-requested:@me") })
    _ = try await r.c.call(GitHubPRs(repoId: r.repo.id, mergedSince: Date(timeIntervalSince1970: 1_800_000_000)))
    #expect(calls(r).contains { $0.contains("--state merged") && $0.contains("merged:>=2027-01-15T08:00:00Z") })
    // A filter it doesn't know is refused, not read as "open".
    await #expect(throws: RPCError.self) {
        try await r.c.call("github.prs", .obj(["repoId": .string(r.repo.id), "filter": "clsoed"]))
    }
    let all = try await r.c.call("github.issues", .obj(["repoId": .string(r.repo.id)])).array ?? []
    #expect(all.first?["labels"]?.array?.first?.string == "bug")
    #expect(calls(r).last { $0.hasPrefix("issue list") }?.contains("--assignee") == false)
    _ = try await r.c.call("github.issues", .obj(["repoId": .string(r.repo.id), "filter": "mine"]))
    #expect(calls(r).last { $0.hasPrefix("issue list") }?.contains("--assignee @me") == true)
}

@Test func theBranchsPullRequestIsCachedForTwoMinutes() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await workspace(r, "feat/x")
    let n0 = calls(r).filter { $0.contains("--head feat/x") }.count
    let first = try await r.c.call("github.branchPR", .obj(["worktreeId": .string(wt.id)]))
    #expect(first["number"]?.int == 7)
    _ = try await r.c.call("github.branchPR", .obj(["worktreeId": .string(wt.id)]))
    #expect(calls(r).filter { $0.contains("--head feat/x") }.count == n0 + 1)   // the second answer didn't ask gh again
    // gh that couldn't tell isn't "no pull request" for two minutes: it says so, and the next read asks again.
    let down = try await workspace(r, "gh/down")
    for _ in 0..<2 {
        await #expect(throws: (any Error).self) {
            _ = try await r.c.call("github.branchPR", .obj(["worktreeId": .string(down.id)]))
        }
    }
    #expect(calls(r).filter { $0.contains("--head gh/down") }.count == 2)
}

@Test func ciRunsJobsLogsAndRerunsGoThroughGh() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await workspace(r, "feat/x")
    let runs = try await r.c.call("ci.runs", .obj(["worktreeId": .string(wt.id)]))
    #expect(
        runs["branch"]?.string == "feat/x" && runs["runs"]?.array?.first?["id"]?.int == 99
            && runs["runs"]?.array?.first?["conclusion"]?.string == "failure")
    let jobs = try await r.c.call("ci.jobs", .obj(["worktreeId": .string(wt.id), "run": 99])).array ?? []
    #expect(jobs.first?["name"]?.string == "build" && jobs.first?["steps"]?.array?.first?["name"]?.string == "Compile")
    let log = try await r.c.call("ci.log", .obj(["worktreeId": .string(wt.id), "job": 5])).string ?? ""
    #expect(log.contains("error: boom") && !log.contains("2026-10-20T10:00:00Z"))   // the timestamp column is stripped
    let full = try await r.c.call(CIFullLog(worktreeId: wt.id, job: 5))
    #expect(full.contains("step 2 failed") && calls(r).contains("run view --job 5 --log"))   // the whole log, not its failures
    let report = try await r.c.call("ci.failures", .obj(["worktreeId": .string(wt.id), "job": 5]))
    #expect(report["log"]?.string?.contains("error: boom") == true)
    _ = try await r.c.call("ci.rerun", .obj(["worktreeId": .string(wt.id), "run": 99]))
    #expect(calls(r).contains("run rerun 99 --failed"))
    _ = try await r.c.call("ci.rerunAll", .obj(["worktreeId": .string(wt.id), "run": 99]))
    _ = try await r.c.call("ci.rerunJob", .obj(["worktreeId": .string(wt.id), "job": 5]))
    _ = try await r.c.call("ci.cancel", .obj(["worktreeId": .string(wt.id), "run": 99]))
    #expect(calls(r).contains("run rerun 99"))
    #expect(calls(r).contains("run rerun --job 5") && calls(r).contains("run cancel 99"))
    _ = try await r.c.call(
        "ci.dispatch",
        .obj([
            "worktreeId": .string(wt.id), "workflow": "ci.yml", "branch": "feat/x",
            "inputs": .object(["b": "2", "a": "1"])
        ]))
    #expect(calls(r).contains("workflow run --ref feat/x -f a=1 -f b=2 -- ci.yml"))   // inputs in a stable order
    // The repository names its workflow files: one that reads as an option stays a name.
    _ = try await r.c.call(
        "ci.dispatch", .obj(["worktreeId": .string(wt.id), "workflow": "-Fx=@/etc/passwd.yml", "branch": "feat/x"]))
    #expect(calls(r).contains("workflow run --ref feat/x -- -Fx=@/etc/passwd.yml"))
}

/// CI is asked for every 10 s while a run goes on, queued for a runner too, because that ends by itself. A run that
/// waits for someone's approval may wait for days, so it is asked for once a minute. That doesn't slow down while
/// nothing changes, as the two minutes after a finished run do.
@Test func aRunWaitingForApprovalIsAskedForOnceAMinute() async throws {
    _ = fakeGlab
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await firstWorkspace(r), says = URL(fileURLWithPath: wt.path).appendingPathComponent(".gh-says")
    try FileManager.default.createDirectory(at: says, withIntermediateDirectories: true)
    /// When CI is asked for again while its workflows' newest runs, as gh and glab both write them, are at `statuses`,
    /// and have been for a few readings.
    func again(_ statuses: [String]) async throws -> TimeInterval? {
        let runs = statuses.enumerated().map { n, status in
            #"{"status":"\#(status)","databaseId":\#(n),"displayTitle":"","workflowName":"\#(n)","event":"push","url":"","#
                + #""createdAt":"","id":\#(n),"web_url":"","created_at":"","ref":"\#(n)"}"#
        }
        try "[\(runs.joined(separator: ","))]".write(
            to: says.appendingPathComponent("run-list"), atomically: true, encoding: .utf8)
        let topic = r.d.topic(.init(topic: .ci, key: wt.id)), (sent, next) = await topic.read(false)
        let event = try JSONDecoder().decode(JSONValue.self, from: try #require(sent))
        #expect(event["params"]?["result"]?["runs"]?.array?.count == statuses.count, "\(event)")
        return next.map { Watches.slowed($0, quiet: 3, from: topic.backsOffFrom) }
    }
    let gitHub: [([String], TimeInterval)] = [
        (["in_progress"], 10), (["queued"], 10), (["pending"], 10), (["completed"], 960), (["waiting"], 60),
        (["waiting", "completed"], 60), (["waiting", "queued"], 10)
    ]
    for (statuses, wait) in gitHub { #expect(try await again(statuses) == wait, "GitHub: \(statuses)") }
    try Git.run(["remote", "add", "origin", "git@gitlab.example.com:g/r.git"], cwd: wt.path, remotes: .none)
    let gitLab: [(String, TimeInterval)] = [
        ("running", 10), ("pending", 10), ("waiting_for_resource", 10), ("success", 960), ("manual", 60)
    ]
    for (status, wait) in gitLab { #expect(try await again([status]) == wait, "GitLab: \(status)") }
}

/// A stand-in for `glab`: logs its arguments, answers the merge-request API, and a test's own pipelines.
private let fakeGlab: String = {
    let log = tmp().appendingPathComponent("glab.log").path,
        script = ProcessInfo.processInfo.environment["KELP_GLAB"] ?? ""
    try? """
    #!/bin/sh
    echo "$@" >> '\(log)'
    case "$*" in
      *"-X POST projects/:id/merge_requests"*) echo '{"iid":12,"title":"t","web_url":"https://gitlab.example.com/g/r/-/merge_requests/12","author":{"username":"ada"},"source_branch":"feat/mr","state":"opened"}';;
      *"-X PUT projects/:id/merge_requests/12/merge"*) echo '{"state":"merged"}';;
      *"merge_requests?state=opened"*) echo '[{"iid":4,"title":"Fix y","web_url":"https://gitlab.example.com/g/r/-/merge_requests/4","author":{"username":"bo"},\
    "source_branch":"fix/y","state":"opened","draft":true,"head_pipeline":{"status":"failed"}}]';;
      *"merge_requests?source_branch=feat%2Fgl"*) echo '[{"iid":9,"title":"GL","web_url":"u","author":{"username":"bo"},"source_branch":"feat/gl","state":"merged"}]';;
      *"merge_requests/9"*) echo '{"iid":9,"title":"GL","web_url":"u","author":{"username":"bo"},"source_branch":"feat/gl","state":"merged",\
    "head_pipeline":{"status":"running"}}';;
      *"pipelines?ref="*) cat .gh-says/run-list;;
      "auth status") echo "✓ Logged in to gitlab.example.com as ada (/x/config.yml)" >&2;;
      *"issues?state=opened"*) echo '[{"iid":2,"title":"Bug","description":null,"web_url":"w","labels":["p1"],"assignees":[{"username":"bo"}],"state":"opened"}]';;
      *) echo "unexpected: $*" >&2; exit 1;;
    esac
    """.write(toFile: script, atomically: true, encoding: .utf8)
    chmod(script, 0o755)
    return log
}()

@Test func onGitLabAPullRequestIsAMergeRequestNotAGhCall() async throws {
    let log = fakeGlab
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await workspace(r, "feat/mr")
    // origin looks like GitLab; pushes go to a bare repository here.
    let bare = tmp().path
    try Git.run(["init", "-q", "--bare", bare], cwd: bare, remotes: .none)
    try Git.run(["remote", "add", "origin", "git@gitlab.example.com:g/r.git"], cwd: wt.path, remotes: .none)
    try Git.run(["config", "url.\(bare).pushInsteadOf", "git@gitlab.example.com:g/r.git"], cwd: wt.path, remotes: .none)
    try "x\n".write(toFile: wt.path + "/x.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "x.txt"], cwd: wt.path, remotes: .none)
    try Git.run(["commit", "-qm", "Add x"], cwd: wt.path, remotes: .none)
    let made = try await r.c.call(
        "github.pr-create", .obj(["worktreeId": .string(wt.id), "title": "Add x", "body": "Why", "draft": true]))
    #expect(made["url"]?.string == "https://gitlab.example.com/g/r/-/merge_requests/12")
    let sent = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
    #expect(
        sent.contains("source_branch=feat/mr") && sent.contains("title=Draft: Add x")
            && sent.contains("target_branch=main"))
    _ = try await r.c.call("github.pr-merge", .obj(["worktreeId": .string(wt.id)]))
    #expect(
        ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").contains(
            "merge_requests/12/merge --raw-field squash=true"))
    #expect(!calls(r).contains { ($0.hasPrefix("pr create") && $0.contains("Add x")) || $0.hasPrefix("pr merge 12") })   // gh, which can't talk to GitLab, was never asked
}

@Test func aWorkspaceLinksToItsProjectsPagesFromOrigin() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await workspace(r, "feat/pages")
    #expect(try await r.c.call("git.webPages", .obj(["worktreeId": .string(wt.id)])) == .null)   // no origin: nothing to open
    try Git.run(["remote", "add", "origin", "git@gitlab.example.com:g/r.git"], cwd: wt.path, remotes: .none)
    let pages = try await r.c.call("git.webPages", .obj(["worktreeId": .string(wt.id)]))
    #expect(pages["forge"]?.string == "gitlab" && pages["ci"]?.string == "https://gitlab.example.com/g/r/-/pipelines")
}

/// Whoever watches a project's issues hears the open ones as gh lists them, and why when they can't be read.
@Test func aProjectsOpenIssuesArePushedToWhoWatches() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let heard = OSAllocatedUnfairLock<[IssuesEvent]>(initialState: [])
    r.c.onNotification = { name, params in
        guard name == IssuesEvent.name, let event = try? params.decode(IssuesEvent.self) else { return }
        heard.withLock { $0.append(event) }
    }
    for key in [r.repo.id, "gone"] { r.c.notify(WatchStart(.issues, key)) }
    #expect(try await waitFor(10) { Set(heard.withLock { $0 }.map(\.repo)) == [r.repo.id, "gone"] })
    let events = heard.withLock { $0 }
    let read = try #require(events.first { $0.repo == r.repo.id })
    #expect(read.issues?.map(\.number) == [3] && read.error == nil)
    let failed = try #require(events.first { $0.repo == "gone" })
    #expect(failed.issues == nil && failed.error?.isEmpty == false)
}

/// On GitLab the lists come from its API through glab: merge requests with their pipeline, issues, mine only when asked,
/// and a branch's newest merge request with its pipeline read in full.
@Test func onGitLabListsComeFromItsAPI() async throws {
    let log = fakeGlab
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await workspace(r, "feat/gl")
    try Git.run(["remote", "add", "origin", "git@gitlab.example.com:g/r.git"], cwd: r.repo.path, remotes: .none)
    let prs = try await r.c.call("github.prs", .obj(["repoId": .string(r.repo.id), "filter": "mine"])).array ?? []
    #expect(
        prs.count == 1 && prs[0]["number"]?.int == 4 && prs[0]["isDraft"]?.bool == true
            && prs[0]["state"]?.string == "OPEN")
    #expect(prs[0]["checks"]?["failed"]?.int == 1)
    let issues =
        try await r.c.call("github.issues", .obj(["repoId": .string(r.repo.id), "filter": "mine"])).array ?? []
    #expect(issues.first?["labels"]?.array?.first?.string == "p1" && issues.first?["state"]?.string == "OPEN")
    let sent = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
    #expect(sent.contains("scope=created_by_me") && sent.contains("scope=assigned_to_me"))
    let branch = try await r.c.call("github.branchPR", .obj(["worktreeId": .string(wt.id)]))
    #expect(branch["number"]?.int == 9 && branch["state"]?.string == "MERGED" && branch["checks"]?["pending"]?.int == 1)
}

/// On GitHub a pull request is opened and merged through gh: pushed first, titled from its commits, draft when asked,
/// its URL the last line gh prints; merged by number in the method asked for.
@Test func onGitHubAPullRequestIsOpenedAndMergedThroughGh() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await workspace(r, "feat/gh")
    let bare = tmp().path
    try Git.run(["init", "-q", "--bare", bare], cwd: bare, remotes: .none)
    try Git.run(["remote", "add", "origin", bare], cwd: wt.path, remotes: .none)
    try "x\n".write(toFile: wt.path + "/x.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "x.txt"], cwd: wt.path, remotes: .none)
    try Git.run(["commit", "-qm", "Add gh"], cwd: wt.path, remotes: .none)
    let made = try await r.c.call("github.pr-create", .obj(["worktreeId": .string(wt.id), "draft": true]))
    #expect(made["url"]?.string == "https://github.com/o/r/pull/8")
    #expect(Git.branchExists(bare, "feat/gh", remotes: .none))   // pushed before gh was asked
    let create = calls(r).last { $0.hasPrefix("pr create") } ?? ""
    #expect(create.contains("--title Add gh") && create.contains("--base main") && create.hasSuffix("--draft"))
    _ = try await r.c.call("github.pr-merge", .obj(["worktreeId": .string(wt.id), "pr": 8, "method": "rebase"]))
    #expect(calls(r).contains("pr merge 8 --rebase"))   // the GitLab test's merge is #12, through glab
    // Only the commit that was on screen is merged: a PR that moved on says so instead.
    _ = try await r.c.call("github.pr-merge", .obj(["worktreeId": .string(wt.id), "pr": 8, "head": "abc"]))
    #expect(calls(r).contains("pr merge 8 --squash --match-head-commit abc"))
    await #expect {
        _ = try await r.c.call("github.pr-merge", .obj(["worktreeId": .string(wt.id), "pr": 8, "head": "old"]))
    } throws: {
        "\($0)".contains("new commits since you looked")
    }
}

/// A phone reads the pull request of a chat's branch and merges it, only that one and only at the commit it showed.
@Test func aPhoneMergesThePullRequestItShowed() async throws {
    _ = fakeGh
    let f = try await PairedChat(branch: "feat/phone")
    defer { f.w.d.stop() }
    let pull = try await f.get("pull").body?["pull"]
    #expect(pull?["number"] == .int(7) && pull?["into"] == .string("main") && pull?["head"] == .string("abc"))
    func merge(_ number: Int, _ head: String, _ method: String) async throws -> PhoneBridge.Reply {
        try await f.post(
            "merge", .object(["pr": .int(number), "head": .string(head), "method": .string(method)]))
    }
    for (number, head, method, status) in [
        (7, "", "squash", 400), (7, "abc", "force", 400), (8, "abc", "squash", 409), (7, "old", "squash", 403)
    ] {
        #expect(try await merge(number, head, method).status == status, "\(number) \(head) \(method)")
    }
    #expect(!calls(f.w).contains { $0.hasPrefix("pr merge") && !$0.hasSuffix("old") })
    #expect(try await merge(7, "abc", "merge").status == 204)
    #expect(calls(f.w).contains("pr merge 7 --merge --match-head-commit abc"))
}

/// A remote project on GitHub gets its pull requests and CI as here: gh runs on this Mac, with its login, on the
/// repository the project's origin on the host names, never in the project's folder here.
@Test func aRemoteProjectsPullRequestsComeFromGitHub() async throws {
    _ = fakeGh
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c, host: "gh-\(UUID().uuidString.prefix(6))")
    try Git.run(["remote", "add", "origin", "git@github.com:o/r.git"], cwd: there, remotes: .none)
    let prs = try await c.call("github.prs", .obj(["repoId": .string(repo.id)])).array ?? []
    #expect(prs.first?["number"]?.int == 7)
    let ran = ghLog().filter { $0.hasPrefix("GH_REPO=o/r in ") && $0.contains(": pr list") }
    #expect(!ran.isEmpty && !ran.contains { $0.contains(" in " + repo.path) }, "not in its folder here")
}

/// Publish to GitHub: the owners are the account gh is signed in to, then its organisations. The repository is created
/// from the workspace's folder, as its origin, and pushed; a name taken says so in a sentence, and a repository that has
/// a remote by then is refused before gh runs.
@Test func aRepositoryWithNoRemoteIsPublishedThroughGh() async throws {
    let r = try await rig()
    defer { r.d.stop() }
    let wt = try await firstWorkspace(r)
    #expect(try await r.c.call(GitHubOwners(worktreeId: wt.id)) == ["ada", "acme-labs", "acme-tools"])
    #expect(try await r.c.call(GitBranches(id: wt.id)).unpublished != nil)
    await #expect {
        _ = try await r.c.call(GitHubRepoCreate(worktreeId: wt.id, owner: "ada", name: "taken", visibility: .private))
    } throws: {
        "\($0)".contains("ada/taken already exists on GitHub.")
    }
    let made = GitHubRepoCreate(worktreeId: wt.id, owner: "acme-labs", name: "notes", visibility: .public)
    #expect(try await r.c.call(made) == "https://github.com/acme-labs/notes")
    let create = calls(r).last { $0.hasPrefix("repo create acme-labs/notes") } ?? ""
    #expect(create.contains(" --public --source ") && create.hasSuffix(" --remote origin --push"))
    #expect(try await r.c.call(GitBranches(id: wt.id)).unpublished == nil)
    await #expect { _ = try await r.c.call(made) } throws: { "\($0)".contains("already has a remote") }
}

/// Agents Overview merges only what the user allows on its row, and only the commit they were asked about. A Deny holds
/// until its turn ends, and what GitHub wouldn't merge isn't asked about.
@Test func overviewMergesOnlyWhatTheUserAllows() async throws {
    _ = fakeGh
    let fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let wt = try await firstWorkspace(r), chat = try await r.c.call(OverviewSend(text: "merge order emails"))
    let asking = ForgeAsking(r.d.forges, r.d.sessions.asks)
    func merge(_ number: Int) -> Task<Done, any Error> {
        Task {
            try await Sessions.$asker.withValue(chat.id) {
                try await GitHubPRMerge(worktreeId: wt.id, pr: number).handle(asking, conn: -1)
            }
        }
    }
    func asks() throws -> Session? { try r.d.store.session(chat.id).flatMap { $0.asksPermission ? $0 : nil } }
    let question = "Allow merging \(r.repo.name) #8 Order emails → main (squash, 1 of 2 checks passed)?"

    await #expect { _ = try await merge(9).value } throws: { "\($0)".contains("is a draft") }
    #expect(try asks() == nil)
    let denied = merge(8)
    try #require(try await waitFor(10) { try asks() != nil })
    #expect(try asks()?.summary == question)
    try #require(try await r.c.call(SessionChoose(id: chat.id, answer: "deny", question: question)))
    await #expect(throws: RPCError.self) { try await denied.value }
    await #expect(throws: RPCError.self) { try await merge(8).value }   // refused at once: nobody answers this one
    #expect(!calls(r).contains { $0.hasPrefix("pr merge") })

    r.d.sessions.permissions.endKelpQuestions(chat.id)   // its turn is over
    let allowed = merge(8)
    try #require(try await waitFor(10) { try asks() != nil })
    #expect(try asks()?.summary == question)
    try #require(try await r.c.call(SessionChoose(id: chat.id, answer: "allow", question: question)))
    _ = try await allowed.value
    #expect(calls(r).filter { $0.hasPrefix("pr merge") } == ["pr merge 8 --squash --match-head-commit abc"])
}

/// Failed checks run again for Overview only once the user allows it, told which; their own call isn't asked about.
@Test func overviewRunsFailedChecksAgainWhenTheUserAllowsIt() async throws {
    _ = fakeGh
    let fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let wt = try await firstWorkspace(r), chat = try await r.c.call(OverviewSend(text: "run the tests again"))
    let asking = ForgeAsking(r.d.forges, r.d.sessions.asks)
    func asked(_ answer: String) async throws -> Task<Done, any Error> {
        let call = Task {
            try await Sessions.$asker.withValue(chat.id) {
                try await GitHubPRRerun(worktreeId: wt.id, pr: 8).handle(asking, conn: -1)
            }
        }
        let question = "Allow re-running the failed checks of \(r.repo.name) #8 Order emails · test?"
        try #require(try await waitFor(10) { try r.d.store.session(chat.id)?.summary == question })
        try #require(try await r.c.call(SessionChoose(id: chat.id, answer: answer, question: question)))
        try #require(try await waitFor(10) { try r.d.store.session(chat.id)?.asksPermission == false })
        return call
    }
    let denied = try await asked("deny")
    await #expect(throws: RPCError.self) { try await denied.value }
    #expect(!calls(r).contains { $0.hasPrefix("run rerun") })
    r.d.sessions.permissions.endKelpQuestions(chat.id)
    _ = try await asked("allow").value
    _ = try await r.c.call(GitHubPRRerun(worktreeId: wt.id, pr: 8))
    #expect(calls(r).filter { $0.hasPrefix("run rerun") } == ["run rerun 99 --failed", "run rerun 99 --failed"])
}

/// What can run again: failed or cancelled on GitHub Actions, once their run is over.
@Test(
    arguments: [
        ([("a", "pass", 1)], nil, "no failed checks"), ([], nil, "no failed checks"),
        ([("a", "fail", nil)], nil, "run on GitHub Actions"),
        ([("a", "fail", 1), ("b", "pending", 1)], nil, "still running"),
        ([("a", "fail", 1), ("b", "pending", 2), ("c", "cancel", 3), ("d", "fail", nil)], ["a", "c"], "")
    ] as [([(String, String, Int?)], [String]?, String)])
func whichChecksRunAgain(checks: [(String, String, Int?)], again: [String]?, why: String) throws {
    let all = try checks.map { name, bucket, run in
        let id = run.map { ",\"runId\":\($0)" } ?? ""
        let json = """
            {"name":"\(name)","bucket":"\(bucket)","state":"","workflow":"CI","link":""\(id)}
            """
        return try JSONDecoder().decode(GitHub.Check.self, from: Data(json.utf8))
    }
    if let again {
        #expect(try GitHubPRRerun.failed(all, of: 8).map(\.name) == again)
    } else {
        #expect { _ = try GitHubPRRerun.failed(all, of: 8) } throws: { "\($0)".contains(why) }
    }
}

/// A squash leaves the branch's commits out of the base: its merged pull request says they landed, while the branch is
/// where it was merged.
@Test func aSquashedBranchCanBeArchived() async throws {
    _ = fakeGh
    let fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let chat = try await r.c.call(OverviewSend(text: "tidy up"))
    let mail = try await r.c.call(WorktreeCreate(repoId: r.repo.id, branch: "mail", setup: false)).worktree
    func git(_ args: String...) throws -> String { try Git.line(args, cwd: mail.path, remotes: .none) }
    try "/.gh-says\n".write(toFile: r.repo.path + "/.git/info/exclude", atomically: true, encoding: .utf8)
    let says = URL(fileURLWithPath: mail.path).appendingPathComponent(".gh-says")
    try FileManager.default.createDirectory(at: says, withIntermediateDirectories: true)
    func github(_ state: String, _ head: String) throws {
        try """
        [{"author":{"login":"ada"},"headRefName":"mail","headRefOid":"\(head)","isDraft":false,"number":31,
        "state":"\(state)","title":"Order emails","url":"https://github.com/o/r/pull/31","statusCheckRollup":[]}]
        """.write(to: says.appendingPathComponent("pr-list"), atomically: true, encoding: .utf8)
    }
    try "mail\n".write(toFile: mail.path + "/mail.txt", atomically: true, encoding: .utf8)
    _ = try git("add", "mail.txt")
    _ = try git("commit", "-qm", "Mail")
    let tip = try git("rev-parse", "HEAD")
    let asking = ArchiveAsking(
        ForgeWork(forges: r.d.forges, workspaces: r.d.workspaces, offloads: r.d.offloads), r.d.sessions.asks)
    func archive() -> Task<Done, any Error> {
        Task {
            try await Sessions.$asker.withValue(chat.id) {
                try await WorktreeArchive(id: mail.id).handle(asking, conn: -1)
            }
        }
    }
    for (state, head) in [("OPEN", tip), ("MERGED", "0123abc")] {
        try github(state, head)
        await #expect { _ = try await archive().value } throws: { "\($0)".contains("merged into main") }
    }
    try github("MERGED", tip)
    let allowed = archive()
    try #require(try await waitFor(10) { try r.d.store.session(chat.id)?.asksPermission == true })
    try #require(try await r.c.call(SessionChoose(id: chat.id, answer: "allow")))
    _ = try await allowed.value
    #expect(try r.d.store.worktree(mail.id)?.archived == true)
}

/// Follows a chat's pull request to its merge: the chat gets the failed check's log once, a second chat can't follow the
/// same one, green asks for the user, a paired phone's answer names the commit, and what GitHub merged ends it.
@Test func aPullRequestIsSeenThroughToItsMerge() async throws {
    _ = fakeGh
    let fake = AgentManifest(   // one that a pause can bring back
        id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat", "x"], resumeArgs: ["--resume"])
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    let wt = try await firstWorkspace(r), says = URL(fileURLWithPath: wt.path).appendingPathComponent(".gh-says")
    try FileManager.default.createDirectory(at: says, withIntermediateDirectories: true)
    func github(_ head: String, _ conclusion: String, _ merge: String, state: String = "OPEN") throws {
        let pr = """
            {"author":{"login":"ada"},"headRefName":"mail","headRefOid":"\(head)","isDraft":false,"number":31,
            "state":"\(state)","title":"Order emails","url":"https://github.com/o/r/pull/31","body":"",
            "baseRefName":"main","mergeStateStatus":"\(merge)",
            "statusCheckRollup":[{"name":"unit tests","status":"COMPLETED","conclusion":"\(conclusion)"}]}
            """
        try pr.write(to: says.appendingPathComponent("pr-view"), atomically: true, encoding: .utf8)
        try "[\(pr)]".write(to: says.appendingPathComponent("pr-list"), atomically: true, encoding: .utf8)
    }
    func record(_ id: String) -> Session? { r.d.sessions.existing(id)?.snapshot ?? (try? r.d.store.session(id)) }
    func follow(_ id: String) -> PRFollow? { record(id)?.follow }
    func turn(_ id: String) async throws {
        _ = try await r.c.call(SessionHook(id: id, event: "working"))
        _ = try await r.c.call(SessionHook(id: id, event: "done"))
    }
    var chat = try await r.c.call(SessionCreate(worktreeId: wt.id, agent: "fake", title: "Order emails"))
    let other = try await r.c.call(SessionCreate(worktreeId: wt.id, agent: "fake"))
    try await turn(chat.id)

    try github("a1", "FAILURE", "BLOCKED")
    _ = try await r.c.call(SessionFollow(id: chat.id))
    #expect(follow(chat.id)?.state == .fixing && follow(chat.id)?.what == "test")   // the check `pr checks` names
    #expect(follow(chat.id)?.tries == 1)
    #expect(try await waitFor(15) { try await r.c.call(SessionRead(id: chat.id)).contains("step 2 failed") })
    await #expect { _ = try await r.c.call(SessionFollow(id: other.id)) } throws: {
        "\($0)".contains("already sees #31 through")
    }
    await r.d.follows.look(chat.id)
    #expect(follow(chat.id)?.tries == 1)   // the same commit isn't given twice

    // At its plan's limit a chat is given nothing. Restarted, it's still followed, and the ticker finds it.
    try github("a2", "FAILURE", "BLOCKED")
    try r.d.sessions.edit(chat.id) { $0.limitHit = LimitHit(kind: "5-hour", resets: nil, at: Date()) }
    await r.d.follows.look(chat.id)
    #expect(follow(chat.id)?.tries == 1)
    let old = chat.id
    chat = try await r.c.call(SessionRestart(id: old))
    #expect(follow(chat.id)?.tries == 1)
    await r.d.follows.look(old)
    // The first look may find the chat still starting, and the next is only due 30 s on: each comes a minute later.
    var clock = Date()
    #expect(
        try await waitFor(15) {
            if follow(chat.id)?.tries == 2 { return true }
            clock += 60
            r.d.follows.tick(now: clock)
            return false
        })
    // A paused chat wakes for what it's given.
    try await turn(chat.id)
    #expect(try await pausedWhenIdle(r, chat.id))
    try github("a3", "FAILURE", "BLOCKED")
    await r.d.follows.look(chat.id)
    #expect(try await waitFor(15) { record(chat.id).map { $0.status != .paused } == true })
    #expect(follow(chat.id)?.tries == 3)

    try github("b2", "SUCCESS", "CLEAN")
    _ = try await r.c.call(SessionMarkRead(id: chat.id))
    try await turn(chat.id)
    await r.d.follows.look(chat.id)
    let ready = try #require(record(chat.id))
    #expect(ready.follow?.state == .ready && ready.follow?.head == "b2" && ready.unread)

    try github("b2", "SUCCESS", "CLEAN", state: "MERGED")
    await r.d.follows.look(chat.id)
    #expect(follow(chat.id) == nil)
    try github("b2", "SUCCESS", "CLEAN")
    _ = try await r.c.call(SessionFollow(id: other.id))
    #expect(follow(other.id)?.state == .ready)
    _ = try await r.c.call(SessionFollow(id: other.id, on: false))   // Not Now
    #expect(follow(other.id) == nil)
    #expect(!calls(r).contains { $0.hasPrefix("pr merge") })   // Kelp never merges by itself

    _ = try await r.c.call(SessionFollow(id: chat.id))
    let ask = try #require(follow(chat.id))
    func phone(_ answer: String, _ id: String) async -> JSONValue? {
        let body: [String: JSONValue] = [
            "answer": .string(answer), "question": .string(ask.question), "questionId": .string(id)
        ]
        let asked = PhoneBridge.Ask(n: 1, method: "POST", path: "agents/\(chat.id)/choose", body: .object(body))
        return await r.d.sessions.phone.answer(asked, from: "phone").body?["ok"]
    }
    #expect(await phone("allow", ask.id.uuidString + "/a1") == false)   // the commit an older question was about
    #expect(!calls(r).contains { $0.hasPrefix("pr merge") })
    #expect(await phone("allow", ask.ask) == true)
    #expect(calls(r).filter { $0.hasPrefix("pr merge") } == ["pr merge 31 --squash --match-head-commit b2"])
    #expect(follow(chat.id) == nil)
}
