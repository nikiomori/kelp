import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What a phone reads of the files an agent changed.

/// A phone sees everything a chat's branch changed since it left its base: commits, edits and new files.
@Test func aPhoneReadsWhatAChatChanged() async throws {
    let f = try await PairedChat(branch: "feat/changes")
    defer { f.w.d.stop() }
    func write(_ text: String, _ name: String) throws {
        try text.write(toFile: f.folder + "/" + name, atomically: true, encoding: .utf8)
    }
    let count: JSONValue = .object(["count": .bool(true)])
    #expect(try await f.get("changes", count).body == .object(["count": 0, "added": 0, "removed": 0]))
    try write("one\ntwo\n", "committed.txt")
    try Git.run(["add", "."], cwd: f.folder, remotes: .none)
    try Git.run(["commit", "-qm", "Add"], cwd: f.folder, remotes: .none)
    try write("one\nthree\n", "committed.txt")
    try write("new\n", "new.txt")
    #expect(try await f.get("changes", count).body == .object(["count": 2, "added": 3, "removed": 0]))
    let files = try await f.get("changes").body?["files"]?.array
    #expect(files?.map { $0["path"] } == ["committed.txt", "new.txt"])
    #expect(files?.first?["hunks"]?.array?.first?["lines"] == .array(["+one", "+three"]))
}

/// A chat that has no workspace has changed nothing Kelp knows of.
@Test func aChatOfNoProjectHasNoChanges() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    #expect(try await f.get("changes").body?["count"] == .int(0))
    #expect(try await f.get("pull").body == .object([:]))
}

/// A file past its share, or past what is left for all, comes without its lines; the ones after it still have theirs.
@Test func aPhonesChangesFitOneReply() {
    func file(_ name: String, _ bytes: Int, binary: Bool = false) -> FileDiff {
        let line = DiffLine(kind: .add, text: String(repeating: "x", count: bytes - 4))
        let hunk = Hunk(header: "@@ -1 +1 @@ func a() {", oldStart: 1, newStart: 1, lines: [line])
        return FileDiff(path: name, header: "", hunks: binary ? [] : [hunk], binary: binary)
    }
    let files = PhoneBridge.files(
        [file("big", 60), file("a", 40), file("picture", 9, binary: true), file("b", 40), file("c", 20)],
        budget: 60, perFile: 50)
    #expect(files.map { $0["large"]?.bool == true } == [true, false, false, true, false])
    #expect(files.map { $0["binary"]?.bool == true } == [false, false, true, false, false])
    #expect(files[1]["hunks"]?.array?.first?["name"] == .string("func a() {"))
    #expect(files[0]["added"] == .int(1), "its count is still there")
}

@Test(
    arguments: [
        (false, "CLEAN", nil), (false, "UNSTABLE", nil), (false, nil, nil), (true, "DRAFT", "draft"),
        (false, "DIRTY", "conflicts"), (false, "BEHIND", "behind"), (false, "BLOCKED", "blocked")
    ] as [(Bool, String?, String?)])
func aPhoneSaysWhyAMergeIsHeld(draft: Bool, state: String?, held: String?) {
    var pr = GitHub.PullRequest(
        number: 1, title: "", url: "", author: "", headRefName: "", isDraft: draft, state: "OPEN", checks: .init())
    pr.mergeState = state
    #expect(PhoneBridge.held(pr) == held)
}
