import Testing

@testable import Core

@Test func unpushedIsWhatNoRemoteBranchReaches() {
    func c(_ h: String, _ p: [String], _ refs: [String] = []) -> GraphCommit {
        GraphCommit(hash: h, parents: p, author: "", date: 0, subject: "", refs: refs, lane: 0, top: [], bottom: [])
    }
    // main is two ahead of origin/main; "side" was never published and forks from a pushed commit.
    let list = [
        c("L2", ["L1"], ["HEAD -> main"]), c("S", ["B"], ["side"]), c("L1", ["R"]),
        c("R", ["B"], ["origin/main", "origin/HEAD"]), c("B", [])
    ]
    #expect(Git.unpushed(list, remotes: ["origin/main"]) == ["L2", "L1", "S"])
    #expect(Git.unpushed(list, remotes: []).isEmpty)   // no remote at all: nothing to mark
}

@Test func placesSplitWhatAPullBringsFromOtherBranches() {
    func c(_ h: String, _ p: [String], _ refs: [String] = []) -> GraphCommit {
        GraphCommit(hash: h, parents: p, author: "", date: 0, subject: "", refs: refs, lane: 0, top: [], bottom: [])
    }
    // main has two commits of its own, origin/main two that main hasn't pulled, and a Dependabot branch forks from B.
    let list = [
        c("X1", ["B0"], ["origin/dependabot/x"]), c("U2", ["U1"], ["origin/main"]), c("U1", ["B0"]),
        c("H2", ["H1"], ["HEAD -> main"]), c("H1", ["B0"]), c("B0", [])
    ]
    let cases: [(head: String, upstream: String?, incoming: Set<String>, elsewhere: Set<String>)] = [
        ("H2", "origin/main", ["U2", "U1"], ["X1"]),
        ("H2", nil, [], ["X1", "U2", "U1"]),   // no upstream: nothing comes with a pull
        ("U2", "origin/main", [], ["X1", "H2", "H1"]),   // on origin/main's commit: main is another branch
        ("Z9", "origin/main", [], []),   // HEAD past the commits read
        ("", "origin/main", [], [])
    ]
    for row in cases {
        let places = Git.places(list, head: row.head, upstream: row.upstream)
        let said = "\(row.head) \(row.upstream ?? "-")"
        #expect(places.incoming == row.incoming && places.elsewhere == row.elsewhere, "\(said)")
    }
}
