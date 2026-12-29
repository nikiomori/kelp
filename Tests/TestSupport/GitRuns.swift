import Foundation

/// Counts the git runs a test is about, by git's own word (GIT_TRACE2): those given `variables`, as a project's git
/// runs are given its profile's (`ProjectEnv`).
public final class GitRuns: Sendable {
    private let file = tmp().path + "/runs"
    public init() {}
    public var variables: [String: String] { ["GIT_TRACE2": file, "GIT_TRACE2_BRIEF": "1"] }

    /// The commands run since this was last asked, sorted, as those run side by side come in no order of their own.
    /// What git runs by itself (`diff` a `status` in each submodule) isn't among them.
    public func take() -> [String] {
        let lines = (try? String(contentsOfFile: file, encoding: .utf8))?.split(separator: "\n") ?? []
        try? FileManager.default.removeItem(atPath: file)
        return lines.compactMap { $0.wholeMatch(of: /cmd_name (\S+) \(\1\)/).map { String($0.1) } }.sorted()
    }
}
