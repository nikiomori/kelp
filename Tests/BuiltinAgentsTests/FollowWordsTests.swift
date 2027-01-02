import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private func chat(_ state: PRFollow.State, _ status: AgentStatus = .done, what: String? = "unit tests") -> Session {
    var s = Session(cwd: "/", command: "claude", agent: "claude", status: status)
    var follow = PRFollow(number: 128, title: "Order emails", url: "u/pull/128", base: "main", project: "webshop")
    (follow.state, follow.what, follow.tries, follow.passed, follow.checks) = (state, what, 1, 4, 6)
    s.follow = follow
    return s
}

/// What the chat's row says at each step: how the following goes while it goes, and what it asks once it waits for you.
@MainActor
@Test(
    arguments: [
        (chat(.watching), "Following #128 · 4 of 6 checks passed", nil),
        (chat(.watching, .working), nil, nil),   // what it does now says more
        (chat(.fixing, .working), "#128 · Fixing “unit tests” · try 1 of 3", nil),
        (chat(.fixing, what: nil), "#128 · Merging main in · try 1 of 3", nil),
        (chat(.ready), nil, "Merge this pull request? 4 of 6 checks passed."),
        (chat(.review), nil, "A reviewer asked for changes."),
        (chat(.tried), nil, "3 tries didn’t fix “unit tests”."),
        (chat(.unpushed, what: nil), nil, "The agent stopped and pushed no fix for the conflict with main."),
        (chat(.blocked), nil, "The repository’s rules block the merge.")
    ] as [(Session, String?, String?)])
func aFollowedPullRequestInWords(_ s: Session, _ line: String?, _ asks: String?) {
    #expect(s.followLine == line && s.followWords == asks)
    #expect(s.wantsYou == (asks != nil))
}

/// The question's time counts from when it was asked, on every row: not from the turn before, nor over one after it.
@MainActor @Test func aFollowedPullRequestAsksSinceItWasReady() {
    var s = chat(.ready)
    let asked = Date(timeIntervalSince1970: 1_800_000_000)
    s.statusAt = asked - 600
    s.follow?.since = asked
    #expect(s.since == asked)
    s.worktreeId = "w"
    let pill = StripModel.items([s], workspaces: [("w", "webshop", nil)], now: asked).first
    #expect(pill?.cell == .asks && pill?.since == asked)
    #expect(pill?.words == "Merge this pull request? 4 of 6 checks passed.")
    let putOff = StripModel.key(s)
    s.follow?.since = asked + 60
    #expect(StripModel.key(s) != putOff)
    s.statusAt = asked + 900
    #expect(s.since == asked + 900)
}

/// A finished chat offers Follow to Merge for an open pull request on GitHub that no chat follows, and says which checks failed.
@MainActor @Test func aFinishedChatOffersToFollow() {
    var pr = GitHub.PullRequest(
        number: 128, title: "", url: "https://github.com/o/r/pull/128", author: "", headRefName: "", isDraft: false,
        state: "OPEN", checks: .init(passed: 5, failed: 1))
    var s = Session(cwd: "/", command: "claude", agent: "claude", status: .done, summary: "Opened the pull request.")
    func card() -> OverviewCard {
        OverviewCard(session: s, project: "webshop", folder: "w", pr: pr, uncommitted: [], worked: true)
    }
    #expect(FinishedChat.follows(card(), [s]))
    #expect(FinishedChat.says(card()) == "Opened the pull request. 1 of 6 checks failed.")
    s.summary = "Opened it"
    #expect(FinishedChat.says(card()) == "Opened it. 1 of 6 checks failed.")
    var other = chat(.watching)
    other.follow?.url = pr.url
    #expect(!FinishedChat.follows(card(), [s, other]))
    pr.isDraft = true
    #expect(!FinishedChat.follows(card(), [s]))
    (pr.isDraft, pr.url) = (false, "https://gitlab.com/g/r/-/merge_requests/128")
    #expect(!FinishedChat.follows(card(), [s]))
    (pr.state, pr.url) = ("MERGED", "https://github.com/o/r/pull/128")
    #expect(!FinishedChat.follows(card(), [s]) && FinishedChat.says(card()) == "Opened it")
}
