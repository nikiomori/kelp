import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// A chat that asks or failed: the whole question, and its answers at the foot. A question only the terminal can
/// answer, and a failure, have the way to their chat instead.
struct ChatAsks: View {
    let stage: Stage, need: OverviewNeed, session: Session
    private var app: AppModel { stage.app }
    private var kind: StripCardKind { StripCardKind.of(session) }

    var body: some View {
        let ask = OverviewAsk(session.summary), routine = RoutineAsk(session.summary)
        // What Overview wants to come back to: its times stand in the question.
        let plan = session.role == .overview ? routine : nil
        let (says, asked) =
            kind == .permission
            ? Self.permission(session.summary)
            : (session.summary.isEmpty ? session.statusWords : session.summary, nil)
        let said = AskTold.of(app).said(by: session)
        StageWords(words: plan.map(Self.asks) ?? said[says] ?? says)
            .onChange(of: said) { stage.answers.moved = Date() }   // its answers moved
        if let routine {
            RoutineAsked(ask: routine, named: plan == nil)
        } else if let detail = asked {
            StageCode(text: detail)
        }
        if case .choices(let labels) = kind {
            StageChoices(choices: labels, said: said, wide: stage.wide) { answer($0) }
        }
        AskButtons {
            if kind == .permission {
                permission
            } else {
                MainButton(String(localized: "Open Chat")) {
                    if stage.answers.stands() { app.workbench.focus(session: session.id) }
                }
            }
        }
    }

    /// What it asks, and what stands in a box of its own under that. A command is announced: the buttons ask about it.
    static func permission(_ summary: String) -> (String, String?) {
        let (title, detail) = StripModel.permission(summary)
        guard detail != nil, title == String(localized: "Allow this command?") else { return (title, detail) }
        return (String(localized: "It wants to run a command:"), detail)
    }

    /// "Allow this routine? Weekdays at 9:00, on your Claude Code plan."
    static func asks(_ plan: RoutineAsk) -> String {
        String(localized: "Allow this routine? \(plan.when), on your \(plan.agent) plan.")
    }

    @ViewBuilder private var permission: some View {
        MainButton(StripModel.allow(session.summary)) { answer("allow") }
        OtherButton(StripModel.deny(session.summary)) { answer("deny") }
        if let kept = StripModel.forSession(session) {
            OtherButton(String(localized: "Allow for This Session")) { answer("session") }
                .help(String(localized: "This Session allows \(kept) until this chat ends."))
        }
    }

    private func answer(_ answer: String) {
        let (app, session) = (app, session)
        stage.answer(need) {
            await StripCard.choose(app, SessionChoose(answer, to: session))
        }
    }
}

/// A chat that a plan limit stopped, with the ways to go on that its own strip offers (`LimitStrip`). The chat it is
/// handed to starts without taking the page's place.
/// Limit: a paused chat can't be told to go on later, because its agent isn't running to be told.
struct ChatAtLimit: View {
    let stage: Stage, need: OverviewNeed, session: Session

    var body: some View {
        StageWords(words: LimitStop.sentence(stage.app.catalog.name(session.agent), session))
        AskButtons { buttons }
    }

    @ViewBuilder private var buttons: some View {
        let (session, app) = (session, stage.app), passed = session.limitHit?.resetAt.map { $0 <= Date() } ?? false
        let taker = LimitStop.pick(LimitStop.takers(for: session, app))
        if let taker {
            MainButton(LimitStop.handOffTitle(taker)) {
                stage.answer(need) {
                    let method = SessionHandoff(
                        id: session.id, agent: taker.id, full: false, prompt: SessionHandoff.goOn, draft: false)
                    guard let next = await app.call(method) else { return false }
                    app.upsert(next)
                    return true
                }
            }
        }
        if let later = LimitStop.laterTitle(session), passed || session.status != .paused {
            OtherButton(later) { stage.answer(need) { await LimitStop.continueLater(session, app) } }
        }
    }
}

/// A chat whose followed pull request waits for the user (`PRFollow`): green, it asks once whether to merge it. Not Now
/// and Stop Following end the following, and the pull request stays open. A goal can't go on without its own, so there
/// Not Now leaves it for later, as everywhere.
struct ChatToMerge: View {
    let stage: Stage, need: OverviewNeed, session: Session, follow: PRFollow
    @State private var files: [GitHub.ChangedFile]?
    private var app: AppModel { stage.app }

    var body: some View {
        Group {
            StageWords(words: Self.line(follow, files: files))
            if follow.state != .ready { StageWords(words: session.followWords ?? "") }
            let more = others
            if follow.state == .ready, more > 0 {
                Text("\(more) more are ready. **Merge All…** under Issues & PRs takes them in together.")
                    .font(.ui(TextSize.body)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            AskButtons {
                if follow.state == .ready, session.worktreeId != nil {
                    MainButton(String(localized: "Merge…"), act: merge)
                    OtherButton(String(localized: "Open Pull Request"), act: open)
                } else {
                    // Why it can't be merged is on its page.
                    MainButton(String(localized: "Open Pull Request"), act: open)
                    OtherButton(String(localized: "Stop Following"), act: leave)
                }
            }
        }
        // What the pull request changes, which only GitHub says. Without an answer the line goes without it.
        .task(id: follow.ask) {
            guard let repo = app.worktree(session.worktreeId)?.repoId else { return }
            files = await app.quiet(GitHubPRView(repoId: repo, pr: follow.number))?.files
        }
    }

    /// Whether it is asked about once: a green one that no goal waits for.
    static func asksOnce(_ session: Session, _ app: AppModel) -> Bool {
        let tasks = app.trees.filter { !$0.state.isOver }.flatMap(\.tasks)
        return session.follow?.state == .ready && !tasks.contains { app.chat(of: $0)?.id == session.id }
    }

    /// "#132 · all 5 checks passed · 3 files, +84 −12"
    static func line(_ follow: PRFollow, files: [GitHub.ChangedFile]?) -> String {
        var parts = ["#\(follow.number)"]
        if follow.checks > 0 {
            parts.append(
                follow.passed == follow.checks
                    ? String(localized: "all \(follow.checks) checks passed")
                    : String(localized: "\(follow.passed) of \(follow.checks) checks passed"))
        }
        if let files, !files.isEmpty {
            let lines = files.reduce((0, 0)) { ($0.0 + $1.additions, $0.1 + $1.deletions) }
            parts.append(String(localized: "\(files.count) files") + ", +\(lines.0) −\(lines.1)")
        }
        return parts.joined(separator: " · ")
    }

    /// How many others of the project could go in now, which Merge All takes together.
    private var others: Int {
        guard let repo = app.worktree(session.worktreeId)?.repoId else { return 0 }
        return (app.latest(PRsEvent.self, repo)?.prs ?? []).count {
            $0.isReady && $0.number != follow.number && $0.baseRefName == follow.base
        }
    }

    private func open() {
        guard stage.answers.stands(), let repo = app.worktree(session.worktreeId)?.repoId else { return }
        app.workbench.open(TabURI.pullRequest(repo: repo, number: follow.number), project: repo)
    }
    private func merge() {
        guard stage.answers.stands() else { return }
        let (app, session, follow, stage, need) = (app, session, follow, stage, need)
        Task {
            guard let workspace = session.worktreeId,
                await confirm(
                    String(localized: "Merge #\(String(follow.number))?"),
                    detail: String(localized: "“\(follow.title)” goes into \(follow.base) as one commit."),
                    action: String(localized: "Merge"))
            else { return }
            stage.answers.act(need, app: app, confirmed: true) {
                let merge = GitHubPRMerge(
                    worktreeId: workspace, pr: follow.number, method: "squash", head: follow.head)
                guard await app.call(merge) != nil else { return false }
                return await app.call(SessionFollow(id: session.id, on: false)) != nil
            }
        }
    }
    private func leave() {
        let (app, id) = (app, session.id)
        stage.answer(need) { await app.call(SessionFollow(id: id, on: false)) != nil }
    }
}
