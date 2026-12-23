import Foundation
import Testing

@testable import Core
@testable import GitKit

/// A graph for a test: one commit a line, top to bottom, as "hash: parent parent".
private func history(_ text: String) -> [(hash: String, parents: [String])] {
    text.split(separator: "\n").map { line in
        let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return (parts[0], parts.count > 1 ? parts[1].split(separator: " ").map(String.init) : [])
    }
}

/// A branch one commit long, `X`, started from `B` four rows down, beside the branch checked out (`T1` to `B`).
private let far = history(
    """
    X: B
    T1: T2
    T2: T3
    T3: B
    B:
    """)
private let trunk: Set<String> = ["T1", "T2", "T3", "B"]

/// A line with no commit on it for more rows than it may run holds no lane: it runs out under its commit and comes
/// back at the parent, and the rows between draw the branch checked out alone. One that reaches is drawn whole.
@Test(arguments: [(3, true), (4, false), (Int.max, false)])
func aLineTooLongToItsParentIsCut(reach: Int, cut: Bool) {
    let rows = Git.lanes(far, trunk: trunk, reach: reach)
    #expect(rows[0].cutOut == (cut ? [GraphCut(first: true, line: 1, to: "B")] : []))
    #expect(rows[0].bottom == (cut ? [] : [[1, 1]]))
    for between in rows[1...3] {
        #expect(between.top.contains([1, 1]) == !cut && between.bottom.contains([1, 1]) == !cut)
    }
    #expect(rows[4].cutIn == (cut ? 1 : nil))
    #expect(rows[4].top.contains([1, 0]) == !cut)
}

/// The branch checked out is the left lane, even under a newer commit of another branch, and nothing else takes
/// that lane. With no branch told, the first row takes it, as before.
@Test(arguments: [(["T1", "T2"], [1, 0, 0]), ([], [0, 1, 0])] as [(Set<String>, [Int])])
func theBranchCheckedOutHoldsTheLeftLane(trunk: Set<String>, lanes: [Int]) {
    let rows = Git.lanes(
        history(
            """
            N: T2
            T1: T2
            T2:
            """), trunk: trunk, reach: 8)
    #expect(rows.map(\.lane) == lanes)
}

/// The branch checked out is drawn whole however far its next commit is: another branch's five commits stand between
/// two of its own, and its line runs through every one of their rows.
@Test func theBranchCheckedOutIsNeverCut() {
    let rows = Git.lanes(
        history(
            """
            T1: T2
            a1: a2
            a2: a3
            a3: a4
            a4: a5
            a5: T2
            T2:
            """), trunk: ["T1", "T2"], reach: 2)
    #expect(rows[0].cutOut.isEmpty && rows[0].bottom == [[0, 0]])
    for row in rows[1...5] { #expect(row.top.first == [0, 0] && row.bottom.first == [0, 0]) }
    #expect(rows[6].lane == 0 && rows[6].cutIn == nil)
}

/// A line has one number from its tip down its first parents, so its colour stays whatever lane it runs in: the
/// branch checked out is 0, each branch merged into it has its own, and a cut line has the same at both its ends.
@Test func aLineKeepsItsNumberDownItsFirstParents() {
    let merged = history(
        """
        M: P1 a1
        a1: a2
        a2: B
        P1: N b1
        b1: B
        N: B
        B:
        """)
    let rows = Git.lanes(merged, trunk: ["M", "P1", "N", "B"], reach: 8)
    #expect(rows.map(\.line) == [0, 1, 1, 0, 2, 0, 0])
    #expect(rows[0].bottom == [[0, 0], [0, 1]] && rows[0].bottomLines == [0, 1])
    #expect(rows[3].topLines == [0, 1] && rows[3].bottomLines == [1, 0, 2])   // a's line runs on beside b's

    let cut = Git.lanes(far, trunk: trunk, reach: 3)
    #expect(cut[0].line == 1 && cut[0].cutOut.map(\.line) == [1] && cut[4].cutIn == 1)
}

/// A merge whose other parent is far away says so under its dot, from the side, in that parent's line: the branch
/// checked out merged into another is line 0 there.
@Test func aFarMergedLineIsCutFromTheSide() {
    let rows = Git.lanes(
        history(
            """
            X: x1 B
            x1:
            T1: T2
            T2: T3
            T3: B
            B:
            """), trunk: ["T1", "T2", "T3", "B"], reach: 3)
    #expect(rows[0].cutOut == [GraphCut(first: false, line: 0, to: "B")])
    #expect(rows[0].bottom == [[1, 1]] && rows[5].cutIn == 0)
}

/// The branch checked out is found by its HEAD among the rows' refs, attached or not, and followed down its first
/// parents. Without it among the rows there is none.
@Test(arguments: [("HEAD -> main", ["T1", "T2"]), ("HEAD", ["T1", "T2"]), ("main", [])])
func theBranchCheckedOutIsReadFromTheRows(ref: String, expected: [String]) {
    let rows: [(hash: String, parents: [String], refs: [String])] = [
        ("N", ["T2"], ["origin/side"]), ("T1", ["T2", "other"], [ref, "origin/main"]), ("T2", ["gone"], [])
    ]
    #expect(Git.trunk(rows) == Set(expected))
}

/// In a repository, the graph puts the commit checked out on line 0 in the left lane and another branch's beside it,
/// whichever of the two is newer.
@Test func theGraphOfARepositoryKeepsItsBranchLeft() throws {
    let repo = try tempRepo()
    func commit(_ name: String) throws {
        try name.write(toFile: repo + "/\(name).txt", atomically: true, encoding: .utf8)
        try Git.run(["add", "\(name).txt"], cwd: repo, remotes: .none)
        try Git.run(["-c", "maintenance.auto=false", "commit", "-qm", name], cwd: repo, remotes: .none)
    }
    try Git.run(["checkout", "-q", "-b", "side"], cwd: repo, remotes: .none)
    try commit("side")
    try Git.run(["checkout", "-q", "main"], cwd: repo, remotes: .none)
    try commit("main")
    let graph = try Git.graph(repo, limit: 20, remotes: .none).commits
    let mine = try #require(graph.first { $0.subject == "main" })
    let other = try #require(graph.first { $0.subject == "side" })
    #expect(mine.lane == 0 && mine.line == 0)
    #expect(other.lane == 1 && other.line == 1)
    #expect(graph.last?.lane == 0 && graph.last?.line == 0)   // where both started
}

/// A merged pull request's title is the first line GitHub wrote under its merge's subject. Any other commit has none,
/// and neither has a merge without a body.
@Test(
    arguments: [
        ("Merge pull request #12 from a/b", "\nAdd the cart\n\nMore.", "Add the cart"),
        ("Merge pull request #12 from a/b", "", nil), ("Merge branch 'x'", "Add the cart", nil), ("Fix", "Why.", nil)
    ] as [(String, String, String?)])
func aMergedPullRequestHasItsTitle(subject: String, body: String, title: String?) {
    #expect(Git.pullRequestTitle(subject: subject, body: body) == title)
}

/// The graph reads it from the commit's own message.
@Test func theGraphHasAMergedPullRequestsTitle() throws {
    let repo = try tempRepo(), subject = "Merge pull request #12 from a/b"
    try Git.run(
        ["-c", "maintenance.auto=false", "commit", "-q", "--allow-empty", "-m", subject, "-m", "Add the cart\n\nMore."],
        cwd: repo, remotes: .none)
    let newest = try #require(try Git.graph(repo, limit: 5, remotes: .none).commits.first)
    #expect(newest.subject == subject && newest.title == "Add the cart")
}

/// A repository where `main` moved on a long way after `side` left it, by authors a search can tell apart.
private func longSplit() throws -> String {
    let repo = try tempRepo()
    func commit(_ subject: String, _ body: String = "", date: String? = nil, author: String = "Ada <ada@example.com>")
        throws
    {
        let message = ["-m", subject] + (body.isEmpty ? [] : ["-m", body])
        try Git.run(
            ["-c", "maintenance.auto=false", "commit", "-q", "--allow-empty", "--author", author] + message, cwd: repo,
            env: date.map { ["GIT_COMMITTER_DATE": $0] } ?? [:], remotes: .none)
    }
    try Git.run(["branch", "side"], cwd: repo, remotes: .none)
    for number in 1...Git.graphReach + 2 { try commit("Step \(number)", number == 1 ? "Adds the [cart]." : "") }
    // Committed last, so its row is at the top and its line runs past all of the steps.
    try Git.run(["checkout", "-q", "side"], cwd: repo, remotes: .none)
    try commit("On the side", date: "2040-01-01T00:00:00Z", author: "Grace <grace@example.com>")
    try Git.run(["checkout", "-q", "main"], cwd: repo, remotes: .none)
    return repo
}

/// The one every test below reads, and none changes: making it is a dozen commits.
private let split = Result { try longSplit() }

/// Asked for whole, the graph cuts no line, however far it runs; asked for what is checked out, it leaves the other
/// branches' commits out.
@Test(arguments: [(false, false, true, true), (true, false, false, true), (true, true, false, false)])
func aGraphIsWholeOrOneBranchAsAsked(whole: Bool, head: Bool, cut: Bool, side: Bool) throws {
    let commits = try Git.graph(split.get(), limit: 50, remotes: .none, whole: whole, head: head).commits
    #expect(commits.contains { !($0.cutOut ?? []).isEmpty } == cut)
    #expect(commits.contains { $0.subject == "On the side" } == side)
}

/// A search finds commits by any part of their message or author, in any case and as it is typed (a bracket is a
/// bracket, a dash starts no option), each commit once.
@Test(
    arguments: [
        ("SIDE", false, ["On the side"]), ("[cart]", false, ["Step 1"]), ("grace", false, ["On the side"]),
        ("grace", true, []), ("step 1", false, ["Step 10", "Step 1"]), ("--all", false, []), ("none such", false, [])
    ] as [(String, Bool, [String])])
func aSearchFindsCommitsByMessageAndAuthor(text: String, head: Bool, found: [String]) throws {
    let answer = try Git.find(text, in: split.get(), head: head, limit: 50, remotes: .none)
    #expect(Set(answer.commits.map(\.subject)) == Set(found) && answer.commits.count == found.count && !answer.more)
    #expect(answer.commits.allSatisfy { $0.lane == 0 && $0.top.isEmpty && $0.bottom.isEmpty })
}

/// It finds one by the start of its hash too, and says when there is more than it gives.
@Test func aSearchFindsACommitByItsHashAndSaysWhenThereIsMore() throws {
    let repo = try split.get(), one = try #require(try Git.graph(repo, limit: 50, remotes: .none).commits.last)
    let byHash = try Git.find(String(one.hash.prefix(8)), in: repo, head: false, limit: 50, remotes: .none)
    #expect(byHash.commits.map(\.hash) == [one.hash])
    let some = try Git.find("Step", in: repo, head: false, limit: 3, remotes: .none)
    #expect(some.commits.count == 3 && some.more)
}
