import Core
import Foundation
import GitKit
import Integrations

// MARK: - What an agent changed, and its branch's pull request

extension PhoneBridge {
    /// The folder a chat works in: its own branch's folder, or its workspace.
    private func place(of session: Session) throws -> Worktree? {
        guard let id = session.branchFolder == nil ? session.worktreeId : session.branchKey else { return nil }
        return try store.gitPlace(id)
    }

    /// Answers with the files that differ from where the branch left its base, committed or not, and how many lines
    /// each adds and removes. With `count` in the call it answers with the totals alone.
    func changes(_ sent: JSONValue?, of session: Session) async throws -> Reply {
        var diffs: [FileDiff] = []
        if let place = try place(of: session) {
            if Git.nestedRepos(place.path).isEmpty {
                let base = try store.repo(place.repoId)?.baseBranch ?? "main", remotes = setup.remotes
                diffs = try await offloads.run {
                    let left = try Git.leftBase(base, cwd: place.path, remotes: remotes)
                    return try Git.diff(place.path, source: .since(tree: left), remotes: remotes)
                }
            } else {
                // Limit: in a folder of several repositories, only what isn't committed yet.
                diffs = try await call(GitDiff(id: place.id))
            }
        }
        var body: [String: JSONValue] = [
            "count": .int(diffs.count), "added": .int(diffs.reduce(0) { $0 + $1.additions }),
            "removed": .int(diffs.reduce(0) { $0 + $1.deletions })
        ]
        if sent?["count"]?.bool != true { body["files"] = .array(Self.files(diffs)) }
        return Reply(status: 200, body: .object(body))
    }

    /// The files as the page shows them, each line with its mark before it. A file past `perFile` bytes, or past what
    /// is left of `budget`, says `large` in place of its lines: a relay carries 2 MB at most, sealed and in base64.
    static func files(_ diffs: [FileDiff], budget: Int = 400_000, perFile: Int = 100_000) -> [JSONValue] {
        var left = budget
        return diffs.map { file in
            var fields: [String: JSONValue] = [
                "path": .string(file.path), "added": .int(file.additions), "removed": .int(file.deletions)
            ]
            let size = file.hunks.reduce(0) { $0 + $1.lines.reduce(0) { $0 + $1.text.utf8.count + 4 } }
            if file.binary {
                fields["binary"] = .bool(true)
            } else if file.tooLarge == true || size > min(left, perFile) {
                fields["large"] = .bool(true)
            } else {
                left -= size
                fields["hunks"] = .array(file.hunks.map(hunk))
            }
            return .object(fields)
        }
    }

    private static func hunk(_ hunk: Hunk) -> JSONValue {
        // "@@ -1,2 +3,4 @@ func confirm() {": git names what the change is in after the second "@@".
        let name = hunk.header.components(separatedBy: "@@").dropFirst(2).joined(separator: "@@")
        let lines = hunk.lines.map { line in
            let mark =
                switch line.kind {
                case .add: "+"
                case .del: "-"
                case .context: " "
                }
            return JSONValue.string(mark + line.text)
        }
        return .object(["name": .string(name.trimmingCharacters(in: .whitespaces)), "lines": .array(lines)])
    }

    /// Answers with the pull request of the chat's branch, nothing when it has none. Only one on GitHub has a `head` to
    /// merge, because only GitHub is held to the commit the phone showed.
    func pull(of session: Session) async throws -> Reply {
        guard let place = try place(of: session), let found = try await call(GitHubBranchPR(worktreeId: place.id))
        else { return Reply(status: 200, body: .object([:])) }
        // The branch's pull request may be two minutes old; this read is of now, and names the branch it goes to.
        let view =
            try await onGitHub(session) ? try await call(GitHubPRView(repoId: place.repoId, pr: found.number)) : nil
        let pr = view?.pr ?? found
        var fields: [String: JSONValue] = [
            "number": .int(pr.number), "title": .string(pr.title.plainLine), "state": .string(pr.state),
            "passed": .int(pr.checks.passed), "failed": .int(pr.checks.failed), "pending": .int(pr.checks.pending)
        ]
        fields["into"] = view.map { .string($0.baseRefName) }
        fields["head"] = view?.pr.headRefOid.map(JSONValue.string)
        fields["held"] = Self.held(pr).map(JSONValue.string)
        return Reply(status: 200, body: .object(["pull": .object(fields)]))
    }

    /// Why GitHub won't merge it yet; nil while it would, a failed check it allows included.
    static func held(_ pr: GitHub.PullRequest) -> String? {
        if pr.isDraft { return "draft" }
        return ["DIRTY": "conflicts", "BEHIND": "behind", "BLOCKED": "blocked"][pr.mergeState ?? ""]
    }

    /// Merges the pull request the phone showed, only while the commit it showed is still the latest.
    func merge(_ sent: JSONValue?, of session: Session) async throws -> Reply {
        guard let number = sent?["pr"]?.int, let head = sent?["head"]?.string, !head.isEmpty,
            let method = sent?["method"]?.string.flatMap(GitHub.MergeMethod.init)
        else { return .failed(400, "Send {\"pr\", \"head\", \"method\"}.") }
        guard let place = try place(of: session), let workspace = session.worktreeId, try await onGitHub(session),
            try await call(GitHubBranchPR(worktreeId: place.id))?.number == number
        else { return .failed(409, "#\(number) isn't this chat's pull request any more.") }
        _ = try await call(GitHubPRMerge(worktreeId: workspace, pr: number, method: method.rawValue, head: head))
        return Reply(status: 204)
    }

    private func onGitHub(_ session: Session) async throws -> Bool {
        try await call(GitHubForge(worktreeId: session.worktreeId)) == "github"
    }
}
