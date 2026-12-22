import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon

/// An npm lock file that asks for `asked` and locks `packages`, each at its path under node_modules.
private func npm(_ asked: [String], _ packages: [(path: String, version: String, hash: String)]) -> String {
    let own = asked.map { "\"\($0)\": \"*\"" }.joined(separator: ", ")
    let entries = packages.map {
        "\"node_modules/\($0.path)\": {\"version\": \"\($0.version)\", \"integrity\": \"\($0.hash)\"}"
    }
    let all = ["\"\": {\"name\": \"shop\", \"dependencies\": {\(own)}}"] + entries
    return "{\"lockfileVersion\": 3, \"packages\": {\(all.joined(separator: ",\n"))}}"
}
private func crate(_ name: String, _ version: String, _ more: String) -> String {
    "[[package]]\nname = \"\(name)\"\nversion = \"\(version)\"\n\(more)\n"
}
private let registry = "source = \"registry+https://github.com/rust-lang/crates.io-index\"\n"
private func pin(_ name: String, _ state: String) -> String {
    "{\"identity\": \"\(name)\", \"state\": {\(state)}}"
}
private func change(_ name: String, _ old: String?, _ new: String?, _ chosen: Bool? = nil) -> PackageChange {
    PackageChange(name: name, old: old, new: new, chosen: chosen)
}

private struct LockCase: Sendable, CustomTestStringConvertible {
    let testDescription: String, kind: LockFile, old: String, new: String, changes: [PackageChange]?
}
private let lockCases: [LockCase] = [
    .init(
        testDescription: "npm: the asked-for first, then by name; added and removed", kind: .npm,
        old: npm(
            ["react"],
            [("react", "18.3.1", "sha512-a"), ("js-tokens", "4.0.0", "sha512-b"), ("zod", "9.0.0", "sha512-z")]),
        new: npm(
            ["react"], [("react", "19.1.0", "sha512-c"), ("clsx", "2.1.1", "sha512-d"), ("zod", "10.0.0", "sha512-y")]),
        changes: [
            change("react", "18.3.1", "19.1.0", true), change("clsx", nil, "2.1.1", false),
            change("js-tokens", "4.0.0", nil, false), change("zod", "9.0.0", "10.0.0", false)
        ]),
    .init(
        testDescription: "npm: a scoped name, and one inside another package", kind: .npm,
        old: npm([], [("@babel/core", "7.9.0", "sha512-a"), ("a/node_modules/@x/b", "1.0.0", "sha512-b")]),
        new: npm([], [("@babel/core", "7.10.0", "sha512-c"), ("a/node_modules/@x/b", "1.0.1", "sha512-d")]),
        changes: [change("@babel/core", "7.9.0", "7.10.0", false), change("@x/b", "1.0.0", "1.0.1", false)]),
    .init(
        testDescription: "npm: locked twice, the oldest pairs with the oldest, 9 before 10", kind: .npm,
        old: npm([], [("a", "9.0.0", "sha512-a"), ("b/node_modules/a", "10.0.0", "sha512-b")]),
        new: npm([], [("a", "9.1.0", "sha512-c"), ("b/node_modules/a", "10.1.0", "sha512-d")]),
        changes: [change("a", "9.0.0", "9.1.0", false), change("a", "10.0.0", "10.1.0", false)]),
    .init(
        testDescription: "npm: the same version with other contents comes first", kind: .npm,
        old: npm(["react"], [("react", "18.3.1", "sha512-a"), ("left-pad", "1.3.0", "sha512-b")]),
        new: npm(["react"], [("react", "19.1.0", "sha512-c"), ("left-pad", "1.3.0", "sha512-evil")]),
        changes: [change("left-pad", "1.3.0", "1.3.0", false), change("react", "18.3.1", "19.1.0", true)]),
    .init(
        testDescription: "npm: a stronger hash of the same version is no change", kind: .npm,
        old: npm([], [("a", "1.0.0", "sha1-a")]), new: npm([], [("a", "1.0.0", "sha512-b")]), changes: []),
    .init(
        testDescription: "npm: a workspace's folder and its link are no packages, and what it asks for is asked for",
        kind: .npm, old: npm([], [("a", "1.0.0", "sha512-a")]),
        new: """
            {"packages": {"": {}, "web": {"version": "2.0.0", "devDependencies": {"a": "*"}},
            "node_modules/web": {"resolved": "web", "link": true, "version": "2.0.0"},
            "node_modules/a": {"version": "1.1.0", "integrity": "sha512-b"}}}
            """,
        changes: [change("a", "1.0.0", "1.1.0", true)]),
    .init(
        testDescription: "npm 6 isn't read", kind: .npm, old: npm([], []),
        new: "{\"lockfileVersion\": 1, \"dependencies\": {\"a\": {\"version\": \"1.0.0\"}}}", changes: nil),
    .init(
        testDescription: "Cargo: the project's own crate says what is asked for, and isn't listed", kind: .cargo,
        old: crate("shop", "0.1.0", "dependencies = [\n \"serde\",\n]\n")
            + crate("serde", "1.0.1", registry + "checksum = \"a\"")
            + crate("itoa", "1.0.0", registry + "checksum = \"b\""),
        new: crate("shop", "0.2.0", "dependencies = [\n \"serde 1.0.2\",\n]\n")
            + crate("serde", "1.0.2", registry + "checksum = \"c\"")
            + crate("itoa", "1.0.0", registry + "checksum = \"evil\""),
        changes: [change("itoa", "1.0.0", "1.0.0", false), change("serde", "1.0.1", "1.0.2", true)]),
    .init(
        testDescription: "Swift: doesn't say what is asked for; a moved tag; a branch", kind: .swift,
        old: "{\"pins\": [\(pin("grdb", "\"revision\": \"aaaaaaaa1\", \"version\": \"7.1.0\"")), "
            + "\(pin("nio", "\"revision\": \"bbbbbbbb1\", \"version\": \"2.0.0\"")), "
            + "\(pin("kit", "\"branch\": \"main\", \"revision\": \"cccccccc1\""))]}",
        new: "{\"pins\": [\(pin("grdb", "\"revision\": \"dddddddd1\", \"version\": \"7.2.0\"")), "
            + "\(pin("nio", "\"revision\": \"eeeeeeee1\", \"version\": \"2.0.0\"")), "
            + "\(pin("kit", "\"branch\": \"main\", \"revision\": \"ffffffff1\""))]}",
        changes: [
            change("nio", "2.0.0", "2.0.0"), change("grdb", "7.1.0", "7.2.0"),
            change("kit", "main ccccccc", "main fffffff")
        ]),
    .init(
        testDescription: "Swift: the first version of the format", kind: .swift, old: "{\"pins\": []}",
        new:
            "{\"object\": {\"pins\": ["
            + "{\"package\": \"GRDB\", \"state\": {\"revision\": \"abcdefgh\", \"version\": \"7.0.0\"}}]}}",
        changes: [change("GRDB", nil, "7.0.0")]),
    .init(
        testDescription: "a merge conflict isn't read", kind: .cargo, old: crate("a", "1.0.0", registry),
        new: "<<<<<<< HEAD\n" + crate("a", "1.0.0", registry), changes: nil),
    .init(testDescription: "not JSON", kind: .npm, old: npm([], []), new: "oops", changes: nil)
]
@Test(arguments: lockCases) private func aLockFileSaysWhichPackagesChanged(_ c: LockCase) throws {
    let old = try #require(LockedPackages(Data(c.old.utf8), c.kind))
    #expect(LockedPackages(Data(c.new.utf8), c.kind)?.changes(from: old) == c.changes)
}

@Test(arguments: [
    ("1.9.0", "2.0.0", true), ("9.0.0", "10.0.0", true), ("1.2.0", "1.10.0", false), ("0.23.2", "0.25.0", false),
    ("main aaa", "main bbb", false), ("main aaa", "2.0.0", false)
]) func aNewFirstNumberIsAMajorVersion(old: String, new: String, major: Bool) {
    #expect(PackageChange(name: "a", old: old, new: new).major == major)
}

/// Both sides are found, here and on a host: two blobs, the file as it is now, and a side that isn't there.
@Test(arguments: [false, true]) func aDiffsLockFileIsRead(onHost: Bool) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let c = w.c, wt = try await firstWorkspace(w)
    var id = wt.id, there = wt.path
    if onHost {
        _ = localSSH
        there = try makeRepo()
        let repo = try await c.call(RepoAddRemote(host: "box", path: there))
        id = try #require(try await c.call(WorktreeList(repoId: repo.id)).first).id
    }
    let name = "web/package-lock.json", file = URL(fileURLWithPath: there + "/" + name)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    func write(_ version: String) throws {
        try Data(npm(["a"], [("a", version, "sha512-\(version)")]).utf8).write(to: file)
    }
    func commit() throws -> String {
        try Git.run(["add", "."], cwd: there, remotes: .none)
        try Git.run(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "a"], cwd: there, remotes: .none)
        return try Git.line(["rev-parse", "--short", "HEAD:" + name], cwd: there, remotes: .none)
    }
    try write("1.0.0")
    let one = try commit()
    try write("1.1.0")
    let two = try commit()
    try write("2.0.0")
    func changes(_ old: String?, _ new: String?, live: Bool? = nil) async throws -> [PackageChange]? {
        try await c.call(GitPackages(id: id, file: name, old: old, new: new, live: live)).changes
    }
    #expect(try await changes(one, two) == [change("a", "1.0.0", "1.1.0", true)])
    #expect(try await changes(two, nil, live: true) == [change("a", "1.1.0", "2.0.0", true)])
    #expect(try await changes(nil, one) == [change("a", nil, "1.0.0", true)])
    #expect(try await changes(one, nil) == [change("a", "1.0.0", nil, true)])
    try Data("<<<<<<< HEAD\n".utf8).write(to: file)
    #expect(try await changes(two, nil, live: true) == nil)
    await #expect(throws: RPCError.self) { try await c.call(GitPackages(id: id, file: "a.txt", old: one)) }
}

/// A comment on a package quotes the package, which no line of the file reads as: it isn't about lines that are gone.
@Test func aCommentOnAPackageIsNotAboutLostLines() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    try Data("{}\n".utf8).write(to: URL(fileURLWithPath: wt.path + "/package-lock.json"))
    func comment(_ line: Int) -> DiffComment {
        DiffComment(
            worktreeId: wt.id, file: "package-lock.json", startLine: line, endLine: line,
            quote: "react 18.3.1 → 19.1.0", text: "why?")
    }
    let onPackage = comment(0), onLine = comment(1)
    let gone = try CommentPlaces.follow([onPackage, onLine], in: wt.path, SourceControl.of(w.d)).gone
    #expect(gone == [onLine.id])
}
