import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

/// The lines of the staged changes and of the rest, counted apart: a new file is with the rest, and a conflicted one in
/// neither.
@Test func theLinesOfEachSectionAreCountedApart() throws {
    let repo = try Paths.real(tempRepo()) ?? ""
    func write(_ name: String, _ text: String) throws {
        try text.write(toFile: repo + "/" + name, atomically: true, encoding: .utf8)
    }
    func git(_ args: String...) throws { try Git.run(args, cwd: repo, remotes: .none) }
    try write("a.swift", "1\n2\n")
    try write("both.swift", "1\n")
    try write("c.swift", "base\n")
    try git("add", ".")
    try git("commit", "-qm", "base")
    try git("checkout", "-qb", "other")
    try write("c.swift", "theirs\n")
    try git("commit", "-qam", "theirs")
    try git("checkout", "-q", "-")
    try write("c.swift", "ours\n")
    try git("commit", "-qam", "ours")
    _ = try Git.merge(branch: "other", into: repo, keepConflicts: true, remotes: .none)
    try write("both.swift", "1\n2\n")
    try git("add", "both.swift")
    try write("both.swift", "1\n2\n3\n4\n")   // two more since it was staged
    try write("a.swift", "1\n")
    try write("new.swift", "x\ny\nz\n")
    let counted = try Git.sectionStats(repo, remotes: .none)
    #expect(counted.staged.totalAdded == 1 && counted.staged.totalRemoved == 0, "\(counted.staged)")
    #expect(counted.unstaged.totalAdded == 5 && counted.unstaged.totalRemoved == 1, "\(counted.unstaged)")
}

/// The lines of a status just read are what a diff for each number counts, in as few git runs as the status allows:
/// none with only new files, one when each file is in one section, a diff for each number when the status can't tell
/// which lines are whose. `sections` says whether some changes are staged and others aren't.
@Test(arguments: [
    ("nothing changed", 0, false, "rm .env"),
    ("only new files", 0, false, "echo 1 > new.txt"),
    ("edits", 1, false, "echo 1 >> a.txt; rm b.txt; echo 1 > new.txt"),
    ("all staged", 1, false, "rm .env; echo 1 >> a.txt; git mv b.txt moved.txt; git add ."),
    ("some staged", 1, true, "echo 1 >> a.txt; git rm -q b.txt; git add a.txt; echo 1 >> c.txt; echo 1 > new.txt"),
    (
        "names git quotes", 1, true,
        #"mkdir папка; echo 1 > 'папка/a "b".txt'; echo 1 > "$(printf 'x\ny\tz')"; git add папка x*; echo 1 >> 'с пробелом'"#
    ),
    ("no line of text", 1, true, #"printf 'a\0' > a.txt; : > b.txt; git add .; chmod +x c.txt; rm 'с пробелом'"#),
    ("out of the index, still in the folder", 1, true, "git rm -q --cached a.txt; echo 1 >> b.txt"),
    ("a file announced (add -N)", 1, true, "echo 1 >> a.txt; git add a.txt; echo 1 > soon.txt; git add -N soon.txt"),
    ("staged and edited again", 3, true, "echo 1 >> a.txt; git add a.txt; echo 2 >> a.txt; echo 1 >> b.txt"),
    ("a renamed file", 3, true, "git mv a.txt moved.txt; echo 1 >> b.txt"),
    (
        "a conflict", 3, true,
        """
        git switch -qc side; echo side > a.txt; git commit -qam side
        git switch -q main; echo main > a.txt; git commit -qam main; git merge -q side
        echo 1 >> b.txt; git add b.txt; echo 1 >> c.txt
        """
    ),
    (
        "a submodule with a new file", 3, true,
        """
        git -c protocol.file.allow=always submodule --quiet add ./ sub; git commit -qm sub; echo 1 > sub/new.txt
        echo 1 >> a.txt; git add a.txt
        """
    ),
    (
        "before the first commit", 2, true,
        "git switch -q --orphan first; echo 1 > a.txt; git add a.txt; echo 1 > new.txt"
    ),
    (
        "a sparse checkout, without d", 1, true,
        "git sparse-checkout set --no-cone '/*' '!/d'; echo 1 >> a.txt; git add a.txt; echo 1 >> b.txt"
    ),
    (
        "settings of the user's", 1, true,
        """
        for set in status.renames=copies status.showUntrackedFiles=no status.relativePaths=true status.branch=true \\
            status.short=true diff.renames=copies diff.noprefix=true core.fsmonitor=/usr/bin/false; do
            git config "${set%%=*}" "${set#*=}"
        done
        cp a.txt copy.txt; git add copy.txt; echo 1 >> d/e.txt; echo 1 > new.txt
        """
    )
])
func linesAreCountedInAsFewRunsAsTheStatusAllows(state: String, runs: Int, sections: Bool, script: String) throws {
    let repo = try Paths.real(tempRepo()) ?? ""
    func sh(_ script: String) throws { try Subprocess.output(["/bin/sh", "-c", script], cwd: repo, timeLimit: 60) }
    try sh("mkdir d; for f in a.txt b.txt c.txt d/e.txt 'с пробелом'; do printf '1\\n2\\n' > \"$f\"; done")
    try sh("git add . ':!.env'; git commit -qm base; \(script)")
    // On a host too, where the new files, when there are any, are one more run.
    let there = try standIn(for: repo), counter = GitRuns(), log = there.remotes.ssh + ".log"
    ProjectEnv.answer(for: counter) { [counted = counter.variables] in $0 == repo ? counted : [:] }
    defer { ProjectEnv.forget(counter) }
    for (path, remotes) in [(repo, Remotes.none), (there.folder, there.remotes)] {
        let changes = try Git.status(path, limit: FileChange.limit, remotes: remotes)
        _ = counter.take()
        try? FileManager.default.removeItem(atPath: log)
        let lines = try Git.lineStats(path, of: changes, sections: true, remotes: remotes)
        if path == repo {
            #expect(counter.take() == [String](repeating: "diff", count: runs))
        } else {
            let trips = (try? String(contentsOfFile: log, encoding: .utf8))?.split(separator: "\n").count ?? 0
            #expect(trips == runs + (changes.contains(where: \.untracked) ? 1 : 0))
        }
        let each = try Git.sectionStats(path, remotes: remotes)
        #expect(lines.all == (try Git.lineStats(path, remotes: remotes)))
        #expect(lines.staged == (sections ? each.staged : nil) && lines.unstaged == (sections ? each.unstaged : nil))
    }
}
