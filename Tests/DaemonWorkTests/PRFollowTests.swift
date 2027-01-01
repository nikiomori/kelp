import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// What GitHub says at one look: the checks (passed, failed, pending), the merge state and the head commit.
private func view(
    _ checks: (Int, Int, Int), _ merge: String = "BLOCKED", head: String = "a", review: String? = nil,
    draft: Bool = false, state: String = "OPEN"
) -> GitHub.PRView {
    var pr = GitHub.PullRequest(
        number: 8, title: "Order  emails", url: "u", author: "ada", headRefName: "mail", isDraft: draft, state: state,
        reviewDecision: review, checks: .init(passed: checks.0, failed: checks.1, pending: checks.2), headRefOid: head)
    pr.mergeState = merge
    return GitHub.PRView(pr: pr, body: "", baseRefName: "main", files: [], comments: [])
}
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private func follow() -> PRFollow {
    PRFollow(number: 8, title: "", url: "u", base: "main", project: "webshop")
}

/// One look at a pull request with nothing handed out yet: what Kelp does, and what the chat's row then says.
@Test(arguments: [
    (view((4, 0, 2)), AgentStatus.done, PRFollow.Step.nothing, PRFollow.State.watching),
    (view((4, 1, 1)), .done, .nothing, .watching),   // the log can be read once the run is over
    (view((5, 1, 0)), .done, .giveCheck, .fixing),
    (view((5, 1, 0), "UNSTABLE"), .paused, .giveCheck, .fixing),
    (view((5, 1, 0)), .working, .nothing, .watching),   // it may be at this very thing
    (view((5, 1, 0)), .waiting, .nothing, .watching),
    (view((6, 0, 0), "DIRTY"), .done, .giveConflict, .fixing),
    (view((6, 0, 0), "BEHIND"), .done, .giveConflict, .fixing),
    (view((6, 0, 0), "CLEAN"), .done, .nothing, .ready),
    (view((0, 0, 0), "CLEAN"), .done, .nothing, .ready),
    (view((6, 0, 0), "UNKNOWN"), .done, .nothing, .watching),   // GitHub hasn't worked it out
    (view((6, 0, 0), review: "REVIEW_REQUIRED"), .done, .nothing, .watching),
    (view((6, 0, 0), "DRAFT", draft: true), .done, .nothing, .watching),
    (view((6, 0, 0)), .done, .nothing, .blocked),
    (view((5, 1, 0), review: "CHANGES_REQUESTED"), .done, .nothing, .review),   // never the agent's by itself
    (view((6, 0, 0), state: "MERGED"), .done, .end, .watching)
])
func aLookAtAFollowedPullRequest(
    _ view: GitHub.PRView, _ chat: AgentStatus, _ step: PRFollow.Step, _ state: PRFollow.State
) {
    var f = follow()
    #expect(f.take(view, chat: chat, stopped: start, now: start) == step)
    #expect(f.state == state)
}

/// Each new commit that fails is given once, three in all; then the user is asked, and a green one still gets there.
@Test func aChatIsGivenAFailureThreeTimes() {
    var f = follow()
    for (n, head) in ["a", "b", "c"].enumerated() {
        #expect(f.take(view((5, 1, 0), head: head), chat: .done, stopped: start, now: start) == .giveCheck)
        #expect(f.take(view((5, 1, 0), head: head), chat: .working, stopped: start, now: start) == .nothing)
        #expect(f.tries == n + 1 && f.state == .fixing)
    }
    #expect(f.take(view((5, 1, 0), head: "d"), chat: .done, stopped: start, now: start) == .nothing)
    #expect(f.state == .tried && f.state.asks)
    #expect(f.take(view((6, 0, 0), "CLEAN", head: "e"), chat: .done, stopped: start, now: start) == .nothing)
    #expect(f.state == .ready && f.head == "e")
    #expect(f.question == "Allow merging webshop #8 Order emails → main (squash, 6 of 6 checks passed)?")
    #expect(MergeAsk(f.question)?.what == "#8 Order emails → main")
}

/// A chat that ends its turn without a push asks for the user, once a push would have shown on GitHub.
@Test func aChatThatPushedNothingAsksForYou() {
    var f = follow()
    let failed = view((5, 1, 0))
    #expect(f.take(failed, chat: .done, stopped: start.addingTimeInterval(-60), now: start) == .giveCheck)
    func look(_ chat: AgentStatus, stopped: TimeInterval, now: TimeInterval) -> PRFollow.State {
        _ = f.take(failed, chat: chat, stopped: start + stopped, now: start + now)
        return f.state
    }
    #expect(look(.done, stopped: -60, now: 600) == .fixing)   // it hasn't begun: that end was the turn before
    #expect(look(.working, stopped: 5, now: 900) == .fixing)
    #expect(look(.done, stopped: 900, now: 950) == .fixing)
    #expect(look(.done, stopped: 900, now: 1100) == .unpushed)
    #expect(f.since == start + 1100)
}

/// While the agent works or asks something itself, that goes before its pull request; ended, it follows nothing.
@Test(arguments: [
    (AgentStatus.done, true), (.paused, true), (.error, true), (.working, false), (.waiting, false), (.exited, false)
])
func aFollowedPullRequestWaitsForTheChat(_ status: AgentStatus, _ asks: Bool) {
    var s = Session(cwd: "/", command: "claude", agent: "claude", status: status, summary: "Opened it")
    s.follow = follow()
    #expect(!s.followAsks && s.followed == (status != .exited))
    s.follow?.state = .ready
    #expect(s.followAsks == asks)
    let phone = PhoneAgent.from(s, name: "", project: "", workspace: "")
    #expect((phone["ask"]?["later"] == true) == asks)
    #expect(PhonePush.worthTelling(s) == (asks || status == .waiting))
    if asks {
        #expect(phone["status"] == "waiting" && phone["ask"]?["id"]?.string == s.follow?.ask)
        s.follow?.state = .review
        let asked = PhoneAgent.from(s, name: "", project: "", workspace: "")["ask"]
        #expect(asked?["kind"] == "question" && asked?["text"] == "#8: a reviewer asked for changes.")
    }
}

/// Agents Overview may have a pull request followed, in a turn the user began; no other agent may.
@Test func onlyOverviewHasAPullRequestFollowedForYou() throws {
    let call = SessionFollow(id: "chat")
    #expect(!AgentRules.methods.contains(SessionFollow.name))
    #expect(throws: RPCError.self) { try OverviewRules(rights: TurnRights()).check(call, own: "ov") }
    var rights = TurnRights()
    rights.userSent()
    try OverviewRules(rights: rights).check(call, own: "ov")
    let chat = Session(cwd: "/", command: "claude", agent: "claude")
    let shell = Session(cwd: "/", command: "zsh", agent: Session.shellAgent)
    #expect(OverviewRules(rights: rights).reaches(chat, with: call))
    #expect(!OverviewRules(rights: rights).reaches(shell, with: call))
}
