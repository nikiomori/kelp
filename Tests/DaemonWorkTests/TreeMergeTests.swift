import Agents
import Core
import Foundation
import GitKit
import Integrations
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// The manager's look at the tasks' pull requests, and the merges that follow it.

/// A goal whose tasks each have a pull request on a branch of their own that GitHub would merge, in a project whose
/// origin is a folder. The chats are only records.
private struct Line {
    let d: Daemon, trees: Trees, goal: String, path: String, heads: [String: String], chats: [String: String]
    let news = OSAllocatedUnfairLock<[String]>(initialState: []),
        told = OSAllocatedUnfairLock<[String]>(initialState: [])
    let isOn = OSAllocatedUnfairLock(initialState: true)

    /// The tasks by name, each with its pull request's number and the file it changes.
    init(_ tasks: [(name: String, number: Int, file: String)]) throws {
        _ = fakeGh
        d = try Daemon(root: tmp())
        path = try makeRepo()
        let origin = tmp().path + "/origin.git"
        func git(_ args: String..., at folder: String) throws -> String {
            try Git.line(["-c", "user.name=t", "-c", "user.email=t@t"] + args, cwd: folder, remotes: .none)
        }
        try "/.gh-says\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
        _ = try git("clone", "-q", "--bare", path, origin, at: path)
        _ = try git("remote", "add", "origin", origin, at: path)
        _ = try git("fetch", "-q", "origin", at: path)
        let repo = try d.store.save(Repo(name: "tide", path: path))
        var tree = TaskTree(repoId: repo.id, words: "A better tide")
        for task in tasks {
            try tree.add(.init(id: task.name, title: task.name, words: "Do \(task.name).", done: "It is there."))
        }
        try tree.allow(seen: tree.revision)
        var heads: [String: String] = [:], chats: [String: String] = [:]
        for task in tasks {
            let folder = try Git.addWorktree(
                repo: path, branch: task.name, base: "main", into: tmp(), copyFiles: [], remotes: .none)
            try "\(task.name)\n".write(toFile: folder + "/" + task.file, atomically: true, encoding: .utf8)
            _ = try git("add", task.file, at: folder)
            _ = try git("commit", "-qm", task.name, at: folder)
            _ = try git("push", "-q", "origin", "\(task.name):refs/pull/\(task.number)/head", at: folder)
            let place = try d.store.save(Worktree(repoId: repo.id, branch: task.name, path: folder))
            var chat = Session(cwd: folder, command: "fake", agent: "fake", status: .done)
            chat.worktreeId = place.id
            var follow = PRFollow(number: task.number, title: "", url: "u\(task.number)", base: "main", project: "tide")
            heads[task.name] = try git("rev-parse", "HEAD", at: folder)
            (follow.state, follow.head) = (.ready, heads[task.name])
            chat.follow = follow
            try d.store.save(chat)
            chats[task.name] = chat.id
            tree.move(task.name) { ($0.state, $0.chat, $0.worktreeId) = (.working, chat.id, place.id) }
        }
        (goal, self.heads, self.chats) = (try d.store.save(tree).id, heads, chats)
        let (news, told, isOn) = (news, told, isOn)
        trees = Trees(
            d.forges,
            .init(
                live: d.sessions.live, start: { _, _, _ in throw RPCError.updating }, ask: { _ in },
                wake: { words in news.withLock { $0.append(words) } },
                hand: { words, chat in told.withLock { $0.append("\(chat): \(words)") } },
                merges: { isOn.withLock { $0 } }))
    }

    func task(_ name: String) throws -> TreeTask { try #require(try d.store.tree(goal)?[name]) }
    func chat(_ name: String) throws -> Session { try #require(try d.store.session(chats[name] ?? "")) }
    func look() async { await trees.look(goal, following: d.follows) }
    func judge(_ name: String, right: Bool = true, _ words: String = "All of it is there") throws {
        let commit = String((heads[name] ?? "").prefix(10))
        _ = try TreeJudge(id: goal, task: name, commit: commit, right: right, words: words).handle(trees)
    }
    /// The manager was asked about each task, and found it right.
    func allRight() throws {
        for name in heads.keys.sorted() {
            let number = try #require(try d.store.session(chats[name] ?? "")?.follow?.number)
            _ = try trees.change(goal) { tree in
                tree.move(name) { task in
                    task.check = TreeCheck(head: heads[name] ?? "")
                    task.check?.took = 60
                    task.check?.saw(1, of: 1)
                    (task.state, task.number) = (.merging, number)
                }
            }
            try judge(name)
        }
    }

    /// What GitHub says of a pull request.
    func pull(
        _ number: Int, _ name: String, head: String? = nil, state: String = "OPEN", merge: String = "CLEAN",
        check: String = "SUCCESS"
    ) -> String {
        """
        {"author":{"login":"ada"},"headRefName":"\(name)","headRefOid":"\(head ?? heads[name] ?? "")","isDraft":false,
        "number":\(number),"state":"\(state)","title":"\(name)","url":"https://github.com/o/r/pull/\(number)",
        "body":"It works.","baseRefName":"main","mergeStateStatus":"\(merge)","createdAt":"2100-01-01T00:00:00Z",
        "files":[{"path":"a","additions":2,"deletions":1},{"path":"b","additions":3,"deletions":0}],
        "statusCheckRollup":[{"name":"unit","workflowName":"CI","status":"COMPLETED","conclusion":"\(check)",
        "startedAt":"2100-01-01T00:00:00Z","completedAt":"2100-01-01T00:02:00Z"}]}
        """
    }
    func gh(_ what: String, _ answer: String, at name: String? = nil) throws {
        try says(what, answer, in: try name.map { try chat($0).cwd } ?? path)
    }
    /// What gh was asked to change.
    func asked() -> [String] {
        calls(in: [path]).filter { line in ["pr merge", "pr close"].contains { line.hasPrefix($0) } }
    }
}

/// The manager is asked to look, and only its word on that very commit merges it. The user is asked nothing.
@Test func whatTheManagerFoundRightGoesIn() async throws {
    let r = try Line([("share", 12, "share")]), head = try #require(r.heads["share"])
    try r.gh("pr-view", r.pull(12, "share"))
    await r.look()
    let task = try r.task("share")
    #expect(task.state == .merging && task.number == 12 && task.check?.head == head)
    #expect(task.check?.passed == 1 && task.check?.took == 120)
    #expect(task.built == .init(files: 2, added: 5, removed: 1, at: CIRuns.date("2100-01-01T00:00:00Z")))
    let name = "\(r.goal.prefix(8)) share"
    #expect(r.news.withLock { $0 }.count == 1)
    #expect(r.news.withLock { $0.last }?.contains("kelp tree judge \(name) \(head.prefix(10)) right") == true)
    #expect(try !r.chat("share").followAsks && r.chat("share").followed)
    let review = try TreeReview(id: r.goal, task: "share").handle(r.trees)
    for part in ["Do share.", "It is there.", "It works.", "1 file changed", "+share"] {
        #expect(review.contains(part))
    }

    await r.look()
    await r.trees.merge(following: r.d.follows)
    #expect(r.news.withLock { $0 }.count == 1 && r.asked() == [])   // asked once, and it hasn't answered
    for (commit, words) in [("abcdef1234", "Fine"), (String(head.prefix(4)), "Fine"), (head, " ")] {
        #expect(throws: RPCError.self) {
            try TreeJudge(id: r.goal, task: "share", commit: commit, right: true, words: words).handle(r.trees)
        }
    }
    try r.judge("share", "All 3 points are there")
    try r.gh("pr-view", r.pull(12, "share", merge: "UNKNOWN"))
    await r.trees.merge(following: r.d.follows)
    #expect(r.asked() == [])   // another one just went in, and GitHub hasn't looked yet
    try r.gh("pr-view", r.pull(12, "share"))
    try r.gh("pr-view", r.pull(12, "share", state: "MERGED"), at: "share")
    await r.trees.merge(following: r.d.follows)
    #expect(r.asked() == ["pr merge 12 --squash --match-head-commit \(head)"])
    try r.gh("pr-view", r.pull(12, "share", state: "MERGED"))
    await r.look()
    #expect(try r.task("share").state == .merged && r.task("share").check?.words == "All 3 points are there")
}

/// What the manager finds wrong goes back to the task's agent, and the next commit is looked at anew.
@Test func whatTheManagerFoundWrongGoesBack() async throws {
    let r = try Line([("share", 12, "share")]), chat = try r.chat("share").id
    try r.gh("pr-view", r.pull(12, "share"))
    await r.look()
    try r.judge("share", right: false, "The picture is missing.")
    #expect(r.told.withLock { $0 }.first?.hasPrefix("\(chat): Your pull request isn't right yet: The picture") == true)
    await r.look()
    #expect(try r.task("share").state == .working && !r.chat("share").followAsks)
    try r.d.store.save(
        {
            var chat = try r.chat("share")
            chat.follow?.head = "0123456789"
            return chat
        }())
    try r.gh("pr-view", r.pull(12, "share", head: "0123456789"))
    await r.look()
    let task = try r.task("share")
    #expect(task.state == .merging && task.check?.head == "0123456789" && task.check?.tries == 1)
    #expect(task.check?.back == nil && r.news.withLock { $0 }.count == 2)
}

/// With the switch off the user merges each, as they are asked at once, and nothing they judged before goes in.
@Test func theUserMergesWhereTheManagerDoesNot() async throws {
    let r = try Line([("share", 12, "share")])
    try r.allRight()
    await r.look()
    #expect(try !r.chat("share").followAsks)
    r.isOn.withLock { $0 = false }
    await r.look()
    await r.trees.merge(following: r.d.follows)
    #expect(try r.task("share").state == .ready && r.chat("share").followAsks && r.chat("share").unread)
    #expect(r.asked() == [])
}

/// GitHub won't take the merge, so the user is asked, and it isn't tried again.
@Test func aRefusedMergeIsTheUsers() async throws {
    let r = try Line([("share", 12, "share")])
    try r.d.store.save(
        {
            var chat = try r.chat("share")
            chat.follow?.head = "old"   // the stand-in refuses this one
            return chat
        }())
    _ = try r.trees.change(r.goal) { tree in
        var check = TreeCheck(head: "old")
        (check.words, check.at) = ("Fine", Date())
        tree.move("share") { [check] in ($0.state, $0.number, $0.check) = (.merging, 12, check) }
    }
    try r.gh("pr-view", r.pull(12, "share", head: "old"))
    await r.trees.merge(following: r.d.follows)
    await r.look()
    await r.trees.merge(following: r.d.follows)
    #expect(try r.task("share").state == .ready && r.chat("share").followAsks && r.asked().count == 1)
}

/// The connection dropped just then, so the merge is tried again, and nobody is asked.
@Test func aMergeWithoutAnAnswerIsTriedAgain() async throws {
    let r = try Line([("share", 12, "share")])
    try r.allRight()
    try r.gh("pr-view", r.pull(12, "share"))
    try r.gh("pr-merge-fails", "error connecting to api.github.com\ncheck your internet connection")
    await r.trees.merge(following: r.d.follows)
    await r.trees.merge(following: r.d.follows)
    #expect(try r.task("share").check?.isUsers == false && r.asked().count == 2)
    try r.gh("pr-merge-fails", "the base branch policy prohibits the merge")
    await r.trees.merge(following: r.d.follows)
    #expect(try r.task("share").check?.isUsers == true)
}

/// A large change is shown in parts, and is right only once all were. One too large for that is the user's.
@Test(arguments: [(250_000, 3), (600_000, 6)]) func aLargeChangeIsSeenWhole(size: Int, parts: Int) async throws {
    let r = try Line([("share", 12, "share")]), folder = try r.chat("share").cwd
    let lines = (0..<size / 10).map { String(format: "%08d", $0) }.joined(separator: "\n")
    try lines.write(toFile: folder + "/share", atomically: true, encoding: .utf8)
    try Git.run(
        ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qam", "More"], cwd: folder, remotes: .none)
    let head = try Git.line(["rev-parse", "HEAD"], cwd: folder, remotes: .none)
    _ = try r.trees.change(r.goal) { tree in
        tree.move("share") { ($0.state, $0.number, $0.check) = (.merging, 12, TreeCheck(head: head)) }
    }
    try r.gh("pr-view", r.pull(12, "share", head: head))
    func review(_ part: Int? = nil) throws -> String {
        try TreeReview(id: r.goal, task: "share", part: part).handle(r.trees)
    }
    func right() throws {
        _ = try TreeJudge(id: r.goal, task: "share", commit: head, right: true, words: "Fine").handle(r.trees)
    }
    #expect(throws: RPCError.self) { try right() }
    var text = try review()
    guard parts <= TreeReview.parts else {
        #expect(try text.contains("the user merges it") && r.task("share").check?.isUsers == true)
        return
    }
    #expect(text.contains("It is there.") && text.contains("--part 2"))
    #expect(throws: RPCError.self) { try right() }
    for part in 2...parts { text += try review(part) }
    let shown = Set(text.split(separator: "\n"))
    #expect(lines.split(separator: "\n").filter { !shown.contains("+\($0)") }.count < parts)   // but where it is cut
    #expect(throws: RPCError.self) { try review(parts + 1) }
    try right()
    #expect(try r.task("share").isInLine)
}

/// Those that change different files go in as one, and the one with the same lines waits. When the checks fail on them
/// together, nothing goes in and the manager hears of it.
@Test func severalGoInTogetherOrNotAtAll() async throws {
    let r = try Line([("curve", 21, "tide"), ("share", 22, "share"), ("tides", 23, "tide")])
    try r.allRight()
    let pulls = [("curve", 21), ("share", 22), ("tides", 23)].map { r.pull($1, $0) }
    try r.gh("pr-list", "[\(pulls.joined(separator: ","))]")
    try r.gh("repo-view", #"{"mergeCommitAllowed":true}"#)
    try r.gh("pr-create", "https://github.com/o/r/pull/30")
    await r.trees.merge(following: r.d.follows)
    let repo = try r.trees.store.repos()[0].id, joint = try #require(try r.d.store.joint(repo))
    #expect(joint.taken.map(\.number) == [21, 22] && r.asked() == [])
    #expect(try ["curve", "share", "tides"].map { try r.task($0).check?.joint } == [30, 30, nil])
    #expect(try r.task("tides").check?.after == 21)
    #expect(try #require(try r.task("share").check?.ends).timeIntervalSinceNow > 30)
    await r.trees.merge(following: r.d.follows)
    #expect(try r.d.store.joint(repo) == joint && r.asked() == [])   // the third waits for them

    // GitHub had no machine for a check: it is started again, and nothing failed.
    try r.gh("pr-view", r.pull(30, "together", head: joint.head, merge: "UNSTABLE", check: "CANCELLED"))
    try r.gh("pr-checks", #"[{"bucket":"cancel","link":"","name":"unit","state":"CANCELLED","workflow":"CI"}]"#)
    try r.gh("pr-close", "")
    await r.d.follows.joints.look(joint, handing: r.d.follows)
    #expect(try r.d.store.joint(repo) == joint && r.asked() == [])
    #expect(try r.task("share").check?.joint == 30 && r.task("share").check?.tries == 0)

    try r.gh("pr-view", r.pull(30, "together", head: joint.head, merge: "UNSTABLE", check: "FAILURE"))
    try r.gh("pr-checks", #"[{"bucket":"fail","link":"","name":"unit","state":"FAILURE","workflow":"CI"}]"#)
    await r.d.follows.joints.look(joint, handing: r.d.follows)
    #expect(r.asked() == ["pr close 30 --delete-branch"])
    #expect(try r.d.store.joint(repo) == nil)
    for name in ["curve", "share"] {
        let check = try #require(try r.task(name).check)
        #expect(check.joint == nil && check.words == nil && check.tries == 1 && !check.isUsers)
    }
    let said = TaskTree.failedTogether([(try #require(try r.d.store.tree(r.goal)), try r.task("share"))], ["“unit”"])
    #expect(said.contains("#22 (`\(r.goal.prefix(8)) share` at") && said.contains("“unit”"))
}

/// Two that change the same lines go in one after the other, the one found right first.
@Test func theSameLinesGoInOneByOne() async throws {
    let r = try Line([("curve", 21, "tide"), ("tides", 23, "tide")])
    try r.allRight()
    try r.gh("pr-list", "[\(r.pull(21, "curve")),\(r.pull(23, "tides"))]")
    try r.gh("repo-view", #"{"mergeCommitAllowed":true}"#)
    try r.gh("pr-view", r.pull(21, "curve"))
    try r.gh("pr-view", r.pull(21, "curve", state: "MERGED"), at: "curve")
    await r.trees.merge(following: r.d.follows)
    #expect(r.asked() == ["pr merge 21 --squash --match-head-commit \(r.heads["curve"] ?? "")"])
}

/// Somebody closed the joint pull request, so each of them is the user's to merge.
@Test func aClosedJointPullRequestGivesThemBack() async throws {
    let r = try Line([("curve", 21, "tide"), ("share", 22, "share")])
    try r.allRight()
    let repo = try r.trees.store.repos()[0].id
    let parts = ["curve", "share"].map { JointMerge.Part(number: $0 == "curve" ? 21 : 22, title: $0, branch: $0) }
    let joint = JointMerge(repoId: repo, number: 30, head: "abc", taken: parts, leftOut: [], checks: [])
    try r.d.store.save(joint)
    _ = try r.trees.change(r.goal) { tree in
        for name in ["curve", "share"] { tree.move(name) { $0.check?.joint = 30 } }
    }
    try r.gh("pr-view", r.pull(30, "together", head: "abc", state: "CLOSED"))
    await r.d.follows.joints.look(joint, handing: r.d.follows)
    await r.look()
    #expect(try ["curve", "share"].allSatisfy { try r.task($0).state == .ready && r.chat($0).followAsks })
}

private let now = Date()
private func check(_ change: (inout TreeCheck) -> Void = { _ in }) -> TreeCheck {
    var check = TreeCheck(head: "abc")
    check.asked = now
    change(&check)
    return check
}
/// Who is next at a pull request that can go in: the manager, the task's agent or the user.
@Test(
    arguments: [
        (nil, .done, 0, .looks("abc")), (check { $0.head = "old" }, .done, 0, .looks("abc")),
        (check { ($0.head, $0.tries) = ("old", 3) }, .done, 0, .users), (check { $0.isUsers = true }, .done, 0, .users),
        (check(), .done, 0, .waits), (check { $0.asked = now - 1860 }, .done, 0, .users),
        (check { ($0.asked, $0.words) = (now - 1860, "Fine") }, .done, 0, .waits),
        (check { $0.back = now - 600 }, .working, 300, .fixes), (check { $0.back = now - 600 }, .done, 700, .fixes),
        (check { $0.back = now - 600 }, .done, 60, .fixes), (check { $0.back = now - 600 }, .done, 300, .users)
    ] as [(TreeCheck?, AgentStatus, TimeInterval, TreeTask.Merging)])
func whoIsNextAtAMerge(_ check: TreeCheck?, _ status: AgentStatus, _ since: TimeInterval, _ next: TreeTask.Merging) {
    var task = TreeTask(id: "share", title: "Share", words: "Do it.", done: "It is.")
    task.check = check
    var chat = Session(cwd: "/", command: "fake", agent: "fake", status: status)
    chat.statusAt = now - since
    var follow = PRFollow(number: 12, title: "", url: "u", base: "main", project: "tide")
    follow.head = "abc"
    #expect(task.merging(follow, chat, now: now) == next)
}

/// Where no check ran, nothing but its agent says that the work was tested, and the manager is told so.
@Test(arguments: [(0, true), (3, false)]) func aPullRequestWithoutChecksIsCalledThat(passed: Int, says: Bool) throws {
    var task = TreeTask(id: "share", title: "Share", words: "Do it.", done: "It is.")
    var before = TaskTree(repoId: "r1", words: "Share it.")
    (before.id, before.tasks) = ("goal", [task])
    (task.state, task.check) = (.merging, check { $0.passed = passed })
    var after = before
    after.tasks = [task]
    let words = try #require(after.looks(since: before))
    #expect(words.contains("No check ran") == says && words.contains("judge goal share abc right"))
}
