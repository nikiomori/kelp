import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

/// What Source Control shows about branches, read from one for-each-ref: checked against what git itself says.
@Test func branchInfoMatchesGitInEveryState() throws {
    let origin = try tempRepo()
    let repo = tmp().path
    try Git.run(["clone", "-q", origin, repo], cwd: TestIsolation.root, remotes: .none)
    func commit(_ dir: String, _ name: String) throws {
        try name.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
        try Git.run(["add", name], cwd: dir, remotes: .none)
        try Git.run(["commit", "-qm", name], cwd: dir, remotes: .none)
    }
    func short(_ ref: String) throws -> String {
        try Git.run(["rev-parse", "--short", ref], cwd: repo, remotes: .none).trimmingCharacters(
            in: .whitespacesAndNewlines)
    }

    // Even with origin, then 2 ahead and 1 behind.
    var b = try Git.branches(repo, remotes: .none), head = try short("HEAD")
    #expect(b.current == "main" && b.upstream == "origin/main" && b.ahead == 0 && b.behind == 0 && b.head == head)
    #expect(b.remote == ["origin/main"] && b.local == ["main"] && !b.merging)   // origin/HEAD isn't a branch
    try commit(repo, "x")
    try commit(repo, "y")
    try commit(origin, "z")
    try Git.run(["fetch", "-q"], cwd: repo, remotes: .none)
    b = try Git.branches(repo, remotes: .none)
    head = try short("HEAD")
    #expect(b.ahead == 2 && b.behind == 1 && b.head == head)

    // A branch without an upstream, and one whose upstream was deleted.
    try Git.run(["switch", "-q", "-c", "feat/a"], cwd: repo, remotes: .none)
    b = try Git.branches(repo, remotes: .none)
    #expect(b.current == "feat/a" && b.upstream == nil && b.local == ["feat/a", "main"])
    #expect(b.ahead == 2)   // x and y are on no remote: what the graph marks unpushed
    try Git.run(["push", "-q", "-u", "origin", "feat/a"], cwd: repo, remotes: .none)
    #expect(try Git.branches(repo, remotes: .none).upstream == "origin/feat/a")
    try Git.run(["branch", "-q", "-D", "feat/a"], cwd: origin, remotes: .none)
    try Git.run(["fetch", "-q", "--prune"], cwd: repo, remotes: .none)
    b = try Git.branches(repo, remotes: .none)
    #expect(b.current == "feat/a" && b.upstream == nil && b.remote == ["origin/main"])
    #expect(b.ahead == 2)   // origin/feat/a, which had them, is gone

    // Detached: no current branch, HEAD still named.
    try Git.run(["switch", "-q", "--detach", "HEAD~1"], cwd: repo, remotes: .none)
    b = try Git.branches(repo, remotes: .none)
    head = try short("HEAD")
    #expect(b.current == nil && b.head == head && b.upstream == nil)

    // Before the first commit: the branch HEAD will be on, no hash.
    let empty = tmp().path
    try Git.run(["init", "-q", "-b", "trunk"], cwd: empty, remotes: .none)
    b = try Git.branches(empty, remotes: .none)
    #expect(b.current == "trunk" && b.head == nil && b.local.isEmpty)
}

/// The branches a git watch keeps (`LastBranches`) are what git says in every state, however it came to be, and a file
/// changing in the folder starts no git run for them. Each step is read in a shallow clone and, once it's made, in a
/// worktree of it, which has a HEAD of its own and shares the refs.
@Test(arguments: ["files", "reftable"]) func theBranchesKeptAreWhatGitSays(refs: String) throws {
    let origin = try tempRepo(), repo = tmp().path, tree = repo + "-tree"
    var kept = [repo: LastBranches()]
    func git(_ args: [String], in folder: String) throws {
        // A rebase that stops at the program it runs says so with a 1.
        try Git.run(args, cwd: folder, ok: args.contains("--exec") ? [1] : [0], remotes: .none)
    }
    for name in ["one", "two", "three"] { try git(["commit", "-q", "--allow-empty", "-m", name], in: origin) }
    try git(["branch", "late", "HEAD~1"], in: origin)
    let clone = ["clone", "-q", "--depth=2", "--no-single-branch", "file://" + origin, repo]
    guard (try? git(clone + (refs == "files" ? [] : ["--ref-format=reftable"]), in: origin)) != nil else {
        #expect(refs == "reftable")   // git before 2.45 has none
        return
    }
    let steps: [(String, [[String]])] = [
        ("a clone", []),
        ("behind its upstream", [["switch", "-qc", "late", "origin/late"], ["branch", "-qu", "origin/main"]]),
        ("a commit", [["commit", "-q", "--allow-empty", "-m", "mine"]]),
        ("no upstream", [["switch", "-qc", "ветка/\"one\"", "--no-track"]]),
        ("an upstream set, in the config alone", [["branch", "-qu", "origin/late"]]),
        ("a tag named as the upstream", [["tag", "origin/late"]]),
        ("pushed", [["push", "-qu", "origin", "HEAD"]]),
        ("the upstream gone", [["push", "-q", "origin", ":ветка/\"one\""]]),
        ("all refs packed", [["pack-refs", "--all"]]),
        ("a packed branch deleted", [["branch", "-qD", "main"]]),
        ("a worktree on a new branch", [["worktree", "add", "-qb", "agent/work", tree]]),
        ("a commit there", [["-C", tree, "commit", "-q", "--allow-empty", "-m", "theirs"]]),
        ("a merge under way", [["merge", "-q", "--no-ff", "--no-commit", "agent/work"]]),
        ("the merge aborted", [["merge", "--abort"]]),
        ("a rebase stopped there", [["-C", tree, "rebase", "-q", "--exec", "false", "HEAD~1"]]),
        ("the rebase aborted", [["-C", tree, "rebase", "--abort"]]),
        ("detached", [["switch", "-q", "--detach", "origin/main"]]),
        ("short hashes of another length", [["config", "core.abbrev", "12"]]),
        ("no remote", [["remote", "remove", "origin"]]),
        ("before a first commit", [["switch", "-q", "--orphan", "new"]]),
        ("back", [["switch", "-q", "late"], ["remote", "add", "origin", "file://" + origin], ["fetch", "-q"]]),
        ("the whole history", [["branch", "-qu", "origin/main"], ["fetch", "-q", "--unshallow"]])
    ]
    for (name, runs) in steps {
        for args in runs { try git(args, in: repo) }
        if kept[tree] == nil, FileManager.default.fileExists(atPath: tree) { kept[tree] = LastBranches() }
        for (folder, kept) in kept {
            let read = try kept.read(folder, remotes: .none), merge = ["rev-parse", "-q", "--verify", "MERGE_HEAD"]
            #expect(read == (try Git.branches(folder, remotes: .none)), "\(name), \(folder)")
            #expect(read.merging == Git.succeeds(merge, cwd: folder, remotes: .none), "\(name), \(folder)")
            try name.write(toFile: folder + "/note.txt", atomically: true, encoding: .utf8)
            // `quickOnly` refuses to start a program, so this read starts none.
            #expect(try Subprocess.quickOnly { try kept.read(folder, remotes: .none) } == read, "\(name), \(folder)")
        }
    }
}

/// A program that writes a branch's file in place, not as git does, is seen too.
@Test func aBranchWrittenByHandIsReadAgain() throws {
    let repo = try tempRepo(), kept = LastBranches(), file = repo + "/.git/refs/heads/main"
    try Git.run(["commit", "-q", "--allow-empty", "-m", "two"], cwd: repo, remotes: .none)
    let one = try Git.line(["rev-parse", "HEAD~1"], cwd: repo, remotes: .none)
    #expect(try kept.read(repo, remotes: .none).unpublished == 2)
    try (one + "\n").write(toFile: file, atomically: false, encoding: .utf8)
    #expect(try kept.read(repo, remotes: .none).unpublished == 1)
}

/// A count that git failed to give once isn't kept: it's there at the next reading, though no ref moved.
@Test func aCountGitFailedToGiveIsAskedForAgain() throws {
    let repo = try tempRepo(), kept = LastBranches()
    try Git.run(["update-ref", "refs/remotes/origin/main", "HEAD"], cwd: repo, remotes: .none)
    try Git.run(["commit", "-q", "--allow-empty", "-m", "mine"], cwd: repo, remotes: .none)
    let hash = try Git.line(["rev-parse", "HEAD"], cwd: repo, remotes: .none)
    let commit = repo + "/.git/objects/" + hash.prefix(2) + "/" + hash.dropFirst(2)
    try FileManager.default.moveItem(atPath: commit, toPath: commit + ".away")
    #expect(try kept.read(repo, remotes: .none).ahead == nil)
    try FileManager.default.moveItem(atPath: commit + ".away", toPath: commit)
    #expect(try kept.read(repo, remotes: .none).ahead == 1)
}

/// Where the refs can't be seen to move from the folder itself, a host's and one below the checkout's top, the branches
/// are read each time.
@Test func branchesOutOfSightAreReadEachTime() throws {
    let repo = try tempRepo(), there = try standIn(for: repo), below = repo + "/below"
    try FileManager.default.createDirectory(atPath: below, withIntermediateDirectories: true)
    for (folder, remotes) in [(there.folder, there.remotes), (below, Remotes.none)] {
        let kept = LastBranches()
        for name in ["one", "two"] {
            try Git.run(["switch", "-qC", name], cwd: repo, remotes: .none)
            #expect(try kept.read(folder, remotes: remotes).current == name, "\(folder)")
        }
    }
}

@Test func oneFilesStatusLooksOnlyAtIt() throws {
    let repo = try tempRepo()
    defer { try? FileManager.default.removeItem(atPath: repo) }
    try "n\n".write(toFile: repo + "/new.txt", atomically: true, encoding: .utf8)
    try "e\n".write(toFile: repo + "/f.txt", atomically: true, encoding: .utf8)
    #expect(try Git.status(repo, only: "new.txt", remotes: .none).map(\.path) == ["new.txt"])
    #expect(try Set(Git.status(repo, remotes: .none).map(\.path)) == [".env", "new.txt", "f.txt"])
    #expect(try Git.diff(repo, source: .unstaged, file: "new.txt", remotes: .none).map(\.path) == ["new.txt"])
}

@Test func aFileDeletedFromTheFolderLeavesTheList() throws {
    let repo = try tempRepo()
    defer { try? FileManager.default.removeItem(atPath: repo) }
    try FileManager.default.createDirectory(atPath: repo + "/d", withIntermediateDirectories: true)
    try "x\n".write(toFile: repo + "/d/kept.txt", atomically: true, encoding: .utf8)
    try "y\n".write(toFile: repo + "/gone.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "."], cwd: repo, remotes: .none)
    try Git.run(["commit", "-qm", "files"], cwd: repo, remotes: .none)
    try FileManager.default.removeItem(atPath: repo + "/gone.txt")
    try "n\n".write(toFile: repo + "/new.txt", atomically: true, encoding: .utf8)
    #expect(try Set(ProjectFiles.list(repo, remotes: .none)) == ["f.txt", ".env", "d/kept.txt", "new.txt"])
}

@Test func ignoredFilesListTheirFoldersClosed() throws {
    let repo = try tempRepo()
    defer { try? FileManager.default.removeItem(atPath: repo) }
    try FileManager.default.createDirectory(atPath: repo + "/build/sub", withIntermediateDirectories: true)
    for f in ["build/out.o", "build/sub/x.o", "notes.log", ".gitignore"] {
        try "x\n".write(toFile: repo + "/" + f, atomically: true, encoding: .utf8)
    }
    try "build/\n*.log\n".write(toFile: repo + "/.gitignore", atomically: true, encoding: .utf8)
    #expect(try Set(ProjectFiles.ignored(repo, remotes: .none)) == ["build/", "notes.log"])
    #expect(try Set(ProjectFiles.ignored(repo, folder: "build/", remotes: .none)) == ["build/out.o", "build/sub/"])
    #expect(throws: GitError.self) { try ProjectFiles.ignored(repo, folder: "build/../..", remotes: .none) }
}

@Test func fuzzyMatchesWholeCharacters() {
    let nfd = "cafe\u{301}/menu.txt", nfc = "caf\u{E9}/menu.txt"
    #expect(fuzzy(nfd, "café") != nil && fuzzy(nfc, "cafe\u{301}") != nil)   // either way it's stored
    #expect(fuzzy("旗祥/一覧.md", "日") == nil)   // 日's UTF-8 bytes are in 旗祥, the letter isn't
    #expect(fuzzy("Отчёт/План.md", "план") != nil)
}

@Test func aSparseCheckoutListsOnlyWhatsCheckedOut() throws {
    let repo = try tempRepo()
    defer { try? FileManager.default.removeItem(atPath: repo) }
    for d in ["a", "b"] {
        try FileManager.default.createDirectory(atPath: repo + "/" + d, withIntermediateDirectories: true)
        try "\(d)\n".write(toFile: repo + "/\(d)/file.txt", atomically: true, encoding: .utf8)
    }
    try Git.run(["add", "."], cwd: repo, remotes: .none)
    try Git.run(["commit", "-qm", "dirs"], cwd: repo, remotes: .none)
    try Git.run(["sparse-checkout", "set", "--cone", "a"], cwd: repo, remotes: .none)
    let files = try ProjectFiles.list(repo, remotes: .none)
    #expect(files.contains("a/file.txt") && !files.contains("b/file.txt"))
}

@Test func theBranchOfAReftableRepository() throws {
    let d = tmp().path
    guard (try? Git.run(["init", "-q", "-b", "trunk", "--ref-format=reftable"], cwd: d, remotes: .none)) != nil else {
        return
    }   // git before 2.45
    #expect(try String(contentsOfFile: d + "/.git/HEAD", encoding: .utf8).contains(".invalid"))   // the stub the fast path must not believe
    try Git.run(["commit", "-q", "--allow-empty", "-m", "i"], cwd: d, remotes: .none)
    #expect(try Git.currentBranch(d, remotes: .none) == "trunk")
}

/// A linked worktree's branch is read off the HEAD file its `.git` file points at, without a git process: each PR and
/// CI read asks it for each workspace. This git folder holds a HEAD and nothing else, so git itself couldn't answer.
@Test func theBranchOfALinkedWorktreeIsReadOffItsHeadFile() throws {
    let d = tmp().path, gitDir = d + "/repo.git/worktrees/feature"
    try FileManager.default.createDirectory(atPath: gitDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: d + "/feature", withIntermediateDirectories: true)
    try "gitdir: \(gitDir)\n".write(toFile: d + "/feature/.git", atomically: true, encoding: .utf8)
    try "ref: refs/heads/feature/x\n".write(toFile: gitDir + "/HEAD", atomically: true, encoding: .utf8)
    #expect(try Git.currentBranch(d + "/feature", remotes: .none) == "feature/x")
}

/// A repository with no remote at all counts the commits Publish to GitHub would send, and a push says to publish it
/// rather than git's "'origin' does not appear to be a git repository". A remote ends it, even one with no branch yet,
/// and an empty repository has nothing to publish.
@Test func aRepositoryWithNoRemoteIsUnpublished() throws {
    let repo = try tempRepo()
    try "x".write(toFile: repo + "/x", atomically: true, encoding: .utf8)
    try Git.run(["add", "x"], cwd: repo, remotes: .none)
    try Git.run(["commit", "-qm", "x"], cwd: repo, remotes: .none)
    #expect(try Git.branches(repo, remotes: .none).unpublished == 2)
    #expect {
        try Git.remote(repo, .push, remotes: .none)
    } throws: {
        "\($0)" == "No remote yet: publish it in Source Control, or gh repo create"
    }
    try Git.run(["remote", "add", "origin", tmp().path], cwd: repo, remotes: .none)
    #expect(try Git.branches(repo, remotes: .none).unpublished == nil)
    let empty = tmp().path
    try Git.run(["init", "-q", "-b", "main"], cwd: empty, remotes: .none)
    #expect(try Git.branches(empty, remotes: .none).unpublished == nil)
}
