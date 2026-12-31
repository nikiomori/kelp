import Foundation
import TestSupportC

/// One isolation for the whole test process, set up as it loads (TestSupportC's constructor), before any test of any
/// target runs, whichever runs first or alone:
/// - keys (Jira, Linear, agent secrets) go to a keychain service of their own, never the real one;
/// - KELP_HOME, CLAUDE_CONFIG_DIR and CODEX_HOME are throwaway folders and PATH is given (KELP_LOGIN_PATH): nothing reads
///   the user's ~/.kelp, ~/.claude or ~/.codex, nor runs their shell profile;
/// - git reads no ~/.gitconfig or system config (signing, hooks, templates); commits are by "t <t@t>".
/// Values inherited from outside are replaced, not kept: `swift test` run by an agent inside Kelp inherits the real
/// KELP_HOME (and a profile's config dir).
public enum TestIsolation {
    /// The process's own folder, removed when it exits (isolate.c).
    public static let root: String = {
        let r = String(cString: kelp_test_root())
        precondition(
            !r.isEmpty && ProcessInfo.processInfo.environment["KELP_TEST_ISOLATED"] == "1", "test isolation didn't run")
        return r
    }()

    /// The keychain service the tests' keys go to.
    public static var keychainService: String {
        _ = root
        return ProcessInfo.processInfo.environment["KELP_KEYCHAIN_SERVICE"] ?? ""
    }
}

/// A new empty folder under the process's own (short enough for a socket inside it), gone when the tests end.
public func tmp() -> URL {
    let u = URL(fileURLWithPath: TestIsolation.root + "/" + UUID().uuidString.prefix(8))
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

/// A test's own preferences, empty, in the process's folder. Under a name instead of a path each would leave a file in
/// the user's ~/Library/Preferences, which stays there once its values are gone.
public func preferences() -> UserDefaults? { UserDefaults(suiteName: tmp().path + "/preferences") }

/// A test's own copy of the git repository at `template`, made once a run: `git init`, `add` and `commit` for each test
/// add up. Its reflogs say it was made now, as a repository made for the test would: whether a branch is a workspace's
/// own is read from there, within a minute (`Git.made`), and a test late in the run would otherwise get another answer.
/// Every copy has the same first commit, so to Kelp they are copies of one project (`SessionMoveAcross`).
public func copiedRepo(_ template: String) throws -> String {
    let copy = TestIsolation.root + "/" + UUID().uuidString.prefix(8)
    try FileManager.default.copyItem(atPath: template, toPath: copy)
    let logs = copy + "/.git/logs", now = Int(Date().timeIntervalSince1970)
    for log in FileManager.default.enumerator(atPath: logs)?.compactMap({ $0 as? String }) ?? [] {
        guard let lines = try? String(contentsOfFile: logs + "/" + log, encoding: .utf8) else { continue }   // a folder
        try lines.replacingOccurrences(
            of: #"(?m)> \d+ (?=[+-]\d{4}\t)"#, with: "> \(now) ", options: .regularExpression
        )
        .write(toFile: logs + "/" + log, atomically: true, encoding: .utf8)
    }
    return copy
}

/// Whether a file in the Trash (KELP_TRASH, every test's) has a path ending in `name` and holds `text`. A test writes
/// text of its own (`UUID()` in it), so another test's file of the same name doesn't pass for its own.
public func inTheTrash(_ name: String, holding text: String) -> Bool {
    let trash = ProcessInfo.processInfo.environment["KELP_TRASH"] ?? ""
    let all = FileManager.default.enumerator(atPath: trash)?.allObjects as? [String] ?? []
    return all.contains {
        $0.hasSuffix(name) && FileManager.default.contents(atPath: trash + "/" + $0) == Data(text.utf8)
    }
}
