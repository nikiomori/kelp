import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

private func hash(_ repo: String, _ name: String) throws -> String {
    try Git.line(["rev-parse", "HEAD:" + name], cwd: repo, remotes: .none)
}
private func bytes(_ path: String?) -> Data? { path.flatMap { FileManager.default.contents(atPath: $0) } }
private let png = Data([0x89, 0x50, 0x4E, 0x47, 0, 0xFF, 0x0A, 1])

/// A picture's two versions, here and on a host: git's blob byte for byte, and the file as it is now.
@Test(arguments: [false, true]) func aPicturesVersionsAreFound(onHost: Bool) async throws {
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
    let file = URL(fileURLWithPath: there + "/a.png")
    try png.write(to: file)
    try Git.run(["add", "a.png"], cwd: there, remotes: .none)
    try Git.run(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "a"], cwd: there, remotes: .none)
    let blob = try hash(there, "a.png")
    try (png + [2]).write(to: file)
    #expect(bytes(try await c.call(GitPicture(id: id, file: "a.png", blob: String(blob.prefix(7)))).path) == png)
    #expect(bytes(try await c.call(GitPicture(id: id, file: "a.png")).path) == png + [2])
    #expect(
        try await c.call(GitPicture(id: id, file: "a.png", blob: String(repeating: "a", count: 40)))
            == .init(missing: .gone))
    for bad in ["HEAD:a.png", "abcd\nHEAD", "", "--all"] {   // only a hash names a blob
        await #expect(throws: RPCError.self) { try await c.call(GitPicture(id: id, file: "a.png", blob: bad)) }
    }

    // Git LFS: the pointer stands for the picture in the repository's store, once it was downloaded.
    let oid = String(repeating: "ab", count: 32)
    let pointer = "version https://git-lfs.github.com/spec/v1\noid sha256:\(oid)\nsize 8\n"
    try Data(pointer.utf8).write(to: file)
    #expect(try await c.call(GitPicture(id: id, file: "a.png")) == .init(missing: .lfs))
    let store = there + "/.git/lfs/objects/ab/ab"
    try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
    try png.write(to: URL(fileURLWithPath: store + "/" + oid))
    let kept = try #require(try await c.call(GitPicture(id: id, file: "a.png")).path)
    #expect(bytes(kept) == png)
    #expect((kept as NSString).lastPathComponent == "a.png")   // the store names it by its hash, which no app opens
    #expect(GitPicture.version(at: kept) == String(oid.prefix(7)))
    #expect(!FileManager.default.isWritableFile(atPath: kept))
}

@Test func onlyAnLFSPointerIsReadAsOne() {
    let oid = String(repeating: "0f", count: 32), head = "version https://git-lfs.github.com/spec/v1\n"
    #expect(LFSPointer.oid(Data("\(head)oid sha256:\(oid)\nsize 5\n".utf8)) == oid)
    #expect(LFSPointer.oid(Data("oid sha256:\(oid)\n".utf8)) == nil)
    #expect(LFSPointer.oid(Data("\(head)oid sha256:../../../../etc/passwd\n".utf8)) == nil)
    #expect(LFSPointer.oid(png) == nil)
}

/// A comment on a picture is sent with the file's name alone, because it has no line to go to.
@Test func aCommentOnAPictureNamesNoLine() {
    func sent(_ line: Int) -> String {
        CommentSend.message(
            branch: "b",
            comments: [
                DiffComment(worktreeId: "w", file: "a.png", startLine: line, endLine: line, quote: "", text: "dark")
            ])
    }
    #expect(sent(0).contains("1. a.png\n   dark\n"))
    #expect(sent(3).contains("1. a.png:3\n   dark\n"))
}
