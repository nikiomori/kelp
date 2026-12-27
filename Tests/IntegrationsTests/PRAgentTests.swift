import Core
import Foundation
import Testing

@testable import Integrations

/// The agent a pull request names: by the mark one leaves in the description, else by the name its cloud agent starts
/// the branch with. Words about an agent, or its name elsewhere in the branch, name nobody.
@Test(arguments: [
    ("Fix it\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)", "fix/login", "claude"),
    (#"<a href="https://cursor.com/agents/bc-1"><img alt="Open in Web"></a>"#, "ci/faster", "cursor"),
    (#"<a href="https://cursor.com/background-agent?bcId=bc-1">Open</a>"#, "ci/faster", "cursor"),
    ("[Codex Task](https://chatgpt.com/codex/tasks/task_1)", "ci/faster", "codex"),
    ("🤖 Generated with [Claude Code](https://claude.com/claude-code)", "codex/login", "claude"),
    ("", "cursor/ci-workflow-733a", "cursor"), (nil, "codex/login", "codex"), (nil, "copilot/fix-12", "copilot"),
    (nil, "claude/login", "claude"),
    ("Drop the “Generated with Claude Code” line", "docs/attribution", nil), (nil, "fix/codex/login", nil),
    (nil, "cursor-blink", nil), (nil, "main", nil)
])
func aPullRequestNamesItsAgent(body: String?, branch: String, agent: String?) {
    #expect(PRAgent.named(body: body, branch: branch) == agent)
}

/// Each forge's list says which agent made a pull request and when it was opened.
@Test func everyForgesListSaysWhoMadeAPullRequest() throws {
    let github = #"""
        [{"author":{"login":"ada"},"headRefName":"fix","isDraft":false,"number":7,"state":"OPEN","title":"T","url":"",
          "createdAt":"2026-12-24T10:00:00Z","body":"Generated with [Claude Code](https://claude.com/claude-code)"}]
        """#
    let gitlab = #"""
        [{"iid":7,"title":"T","web_url":"","author":{"username":"ada"},"source_branch":"fix","state":"opened",
          "created_at":"2026-12-24T10:00:00Z","description":"Generated with [Claude Code](https://claude.com/claude-code)"}]
        """#
    let bitbucket = #"""
        {"values":[{"id":7,"title":"T","source":{"branch":{"name":"fix"}},"created_on":"2026-12-24T10:00:00Z",
          "description":"Generated with [Claude Code](https://claude.com/claude-code)"}]}
        """#
    let made = [
        try GitHub.parsePullRequests(Data(github.utf8)),
        try JSONDecoder().decode([GitLab.RawMR].self, from: Data(gitlab.utf8)).map(GitLab.pr),
        try BitbucketClient.parsePullRequests(Data(bitbucket.utf8))
    ].flatMap { $0 }
    #expect(made.map(\.agent) == ["claude", "claude", "claude"])
    #expect(made.map(\.createdAt) == Array(repeating: "2026-12-24T10:00:00Z", count: 3))
}
