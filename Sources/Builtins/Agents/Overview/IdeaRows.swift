import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// Things to do next in one card: under the manager's words what it suggests, and under the first field what Kelp sees
/// by itself.
struct IdeaRows<Row: Identifiable, Line: View>: View {
    let rows: [Row]
    @ViewBuilder let line: (Row) -> Line

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                line(row)
                if row.id != rows.last?.id { Divider().padding(.leading, Metrics.chatGap) }
            }
        }
        .groupCard()
    }
}

/// One of them: its project, what to do and why, and the button that does it.
struct IdeaRow<Ways: View>: View {
    let app: AppModel, repoId: String, title: String, why: String
    @ViewBuilder let ways: () -> Ways

    var body: some View {
        HStack(spacing: Metrics.chatGap) {
            if let repo = app.repo(repoId) {
                Image(nsImage: ProjectIcon.image(for: repo.path, app: app)).resizable().scaledToFit()
                    .frame(width: TextSize.of(Metrics.iconMenu), height: TextSize.of(Metrics.iconMenu))
                    .help(repo.name).accessibilityLabel(repo.name)
            }
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: title).font(.ui(TextSize.heading))
                Text(verbatim: why).font(.ui(TextSize.body)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Metrics.gapWide)
            HStack(spacing: Metrics.gapWide) { ways() }.fixedSize()
        }
        .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.radiusLG)
    }
}

/// What the manager suggests, with Start or Merge. What is left for later it doesn't bring up again for a month.
struct ManagerIdeas: View {
    let app: AppModel, ideas: [OverviewIdea]
    @State private var busy: String?

    var body: some View {
        IdeaRows(rows: ideas) { idea in
            IdeaRow(app: app, repoId: idea.repoId, title: idea.title, why: idea.why) {
                Button("Not Now") { settle(idea, yes: false) }.buttonStyle(PointerButtonStyle())
                    .font(.ui(TextSize.body)).foregroundStyle(.secondary)
                Button(idea.pulls == nil ? String(localized: "Start") : String(localized: "Merge")) {
                    settle(idea, yes: true)
                }
                .controlSize(.large)
            }
            .disabled(busy == idea.id)
        }
    }

    private func settle(_ idea: OverviewIdea, yes: Bool) {
        busy = idea.id
        Task { [app] in
            let isIn = if yes, let pulls = idea.pulls { await Self.merge(pulls, in: idea.repoId, app) } else { true }
            if isIn { await app.call(OverviewSettle(id: idea.id, yes: yes)) }
            busy = nil
        }
    }

    /// Merges what the user was shown, and only as it was then: several go in together.
    static func merge(_ pulls: [OverviewFact.Pull], in repo: String, _ app: AppModel) async -> Bool {
        let all = pulls.map { "#\(String($0.number)) \($0.title)" }.joined(separator: "\n")
        let title =
            pulls.count == 1
            ? String(localized: "Merge #\(String(pulls[0].number))?")
            : String(localized: "Merge \(pulls.count) pull requests?")
        guard let folder = app.worktrees.first(where: { $0.repoId == repo })?.id,
            await confirm(title, detail: all, action: String(localized: "Merge"))
        else { return false }
        guard pulls.count == 1 else {
            let picks = pulls.map { GitHubMergeAll.Pick(number: $0.number, head: $0.head) }
            return await app.call(GitHubMergeAll(repoId: repo, prs: picks)) != nil
        }
        let merge = GitHubPRMerge(worktreeId: folder, pr: pulls[0].number, method: "squash", head: pulls[0].head)
        return await app.call(merge) != nil
    }
}

/// Under the first field: what Kelp sees by itself in the user's projects, without an agent. It stays away when there
/// is nothing, and while it isn't known.
struct FirstFacts: View {
    let app: AppModel, model: OverviewModel
    /// Writes to the manager as if the user had typed it.
    let say: (String) -> Void

    var body: some View {
        Group {
            if !model.facts.isEmpty {
                IdeaRows(rows: Array(model.facts.prefix(2))) { fact in
                    IdeaRow(app: app, repoId: fact.repoId, title: Self.title(fact, app), why: why(fact)) {
                        Button(fact.kind == .fails ? String(localized: "Fix Them") : String(localized: "Look at Them"))
                        {
                            act(fact)
                        }
                        .controlSize(.large)
                    }
                }
                .transition(.opacity)
            }
        }
        .task {
            // Decoration: offline or signed out of GitHub there is only the field.
            guard let found = await app.quiet(OverviewFacts()), found != model.facts else { return }
            withAnimation(Motion.reduced ? nil : .easeOut(duration: Motion.appear)) { model.facts = found }
        }
    }

    static func title(_ fact: OverviewFact, _ app: AppModel) -> String {
        switch fact.kind {
        case .fails: String(localized: "The tests on \(app.repo(fact.repoId)?.baseBranch ?? "main") fail")
        case .ready: String(localized: "\(fact.pulls.count) pull requests are ready")
        }
    }
    private func why(_ fact: OverviewFact) -> String {
        let what = fact.kind == .fails ? fact.workflows : fact.pulls.map { "#\(String($0.number)) \($0.title)" }
        return ([app.repo(fact.repoId)?.name].compactMap(\.self) + what.prefix(2)).joined(separator: ", ")
    }
    private func act(_ fact: OverviewFact) {
        switch fact.kind {
        case .fails:
            let name = app.repo(fact.repoId)?.name ?? "", what = fact.workflows.joined(separator: ", ")
            say(
                String(localized: "Fix the tests on \(app.repo(fact.repoId)?.baseBranch ?? "main") in \(name): \(what)")
            )
        case .ready:
            for pull in fact.pulls.prefix(4).reversed() {
                app.workbench.open(
                    TabURI.pullRequest(repo: fact.repoId, number: pull.number), project: fact.repoId)
            }
        }
    }
}
