import Core
import Foundation
import TestSupport
import Testing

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
