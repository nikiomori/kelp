import AppKit
import Core
import DesignKit
import KelpKit

/// What the Issues & Pull Requests panel lists: the rows of a source (PRs, issues, a tracker's tasks), the sources in
/// the bar's order with what each says when it is empty or can't be read, and the lines the table shows.
extension TasksViewController {
    /// What the selected source lists.
    enum Row {
        case pr(GitHub.PullRequest), issue(GitHub.Issue), linear(LinearIssue), jira(JiraIssue)
        var url: String? {
            switch self {
            case .pr(let pr): pr.url
            case .issue(let issue): issue.url
            case .linear(let issue): issue.url
            case .jira(let issue): issue.url
            }
        }
    }
    /// What the bar's switch offers: pull requests and issues, then Linear and Jira once connected. The raw values stay
    /// as they were.
    enum Source: Int, CaseIterable {
        case pulls, issues, linear, jira

        var title: String {
            switch self {
            case .pulls: String(localized: "Pull Requests")
            case .issues: String(localized: "Issues")
            case .linear: String(localized: "Linear")
            case .jira: String(localized: "Jira")
            }
        }
        /// The filter menu's own items, which only a tracker has: pull requests and issues show their parts instead
        /// (`lined`). Linear adds its teams to them.
        var filters: [String] {
            switch self {
            case .pulls, .issues: []
            case .linear: [String(localized: "My Issues")]
            case .jira: [String(localized: "My Open Issues"), String(localized: "Custom JQL…")]
            }
        }
        /// Whether the source is read from the project's forge (gh or glab), so that a missing remote or CLI is what an
        /// error means. Linear and Jira need neither.
        var needsRemote: Bool { self == .pulls || self == .issues }
        /// What the list says when it's empty. Nil means "Nothing Here".
        var none: String? {
            switch self {
            case .pulls: String(localized: "No Open Pull Requests")
            case .issues: String(localized: "No Open Issues")
            case .linear, .jira: nil
            }
        }
    }
    /// What the table shows: the rows, with headings over the parts of a list, and the folding heading of the recently
    /// closed pull requests after them. `ready` is the heading with Merge All…, and a `part` is a pull request under
    /// the joint one that takes it in, or left it out.
    enum Line {
        case heading(String, count: Int? = nil), ready(Int), row(Row), part(JointMerge.Part, left: Bool)
        case closed(count: Int, open: Bool)
        /// Whether a click folds it.
        var folds: Bool { if case .closed = self { true } else { false } }
    }
    /// A PR's or issue's number, which identifies it across a refresh.
    static func number(_ row: Row) -> Int? {
        switch row {
        case .pr(let pr): pr.number
        case .issue(let issue): issue.number
        case .linear, .jira: nil
        }
    }

    /// PRs in their parts (`lines`) with the recently closed ones folded after them, issues in theirs
    /// (`ForgeRows.issueSections`), and a tracker's rows as they came.
    func lined(_ rows: [Row]) -> [Line] {
        let prs = rows.compactMap { if case .pr(let pr) = $0 { pr } else { nil } }
        let issues = rows.compactMap { if case .issue(let issue) = $0 { issue } else { nil } }
        if shown == .issues, issues.count == rows.count {
            return ForgeRows.issueSections(issues, viewer: viewer).flatMap { title, part in
                (title.map { [Line.heading($0)] } ?? []) + part.map { Line.row(.issue($0)) }
            }
        }
        guard shown == .pulls, prs.count == rows.count else { return rows.map(Line.row) }
        let branch = app.worktree(app.workbench.workspaceId)?.branch
        let open = Self.lines(
            prs, joint: joint, base: app.repo(repoId)?.baseBranch, viewer: viewer, branch: branch)
        guard !closed.isEmpty else { return open }
        return open + [.closed(count: closed.count, open: closedOpen)]
            + (closedOpen ? closed.map { Line.row(.pr($0)) } : [])
    }

    /// Folds the recently closed pull requests, or opens them under their heading.
    func foldClosed() {
        closedOpen.toggle()
        lines = lined(rows)
        table.reloadData()
        guard let at = lines.firstIndex(where: \.folds) else { return }
        (table.view(atColumn: 0, row: at, makeIfNecessary: false) as? SectionHeading)?.turn()
    }
}
