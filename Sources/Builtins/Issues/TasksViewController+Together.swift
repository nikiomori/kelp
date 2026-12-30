import AppKit
import Core
import DesignKit
import KelpKit

/// Pull requests that go in together (`GitHubMergeAll`): those ready stand under one heading with Merge All…, and once
/// the user said OK, the joint pull request stands there with what it takes in and what it left out.
extension TasksViewController {
    /// Those going in together now, while their joint pull request is in the list.
    var joint: JointMerge? {
        guard let joint = app.latest(PRsEvent.self, repoId ?? "")?.joint,
            rows.contains(where: { Self.number($0) == joint.number })
        else { return nil }
        return joint
    }

    /// Two or more that GitHub would merge now into the project's base branch; one alone has its own Merge….
    static func ready(_ prs: [GitHub.PullRequest], base: String?) -> [GitHub.PullRequest] {
        let ready = prs.filter { $0.isReady && $0.baseRefName == base }
        return ready.count > 1 ? ready : []
    }

    /// The open pull requests: those going in together, or else those ready to, over the rest in their parts
    /// (`ForgeRows.sections`).
    static func lines(
        _ prs: [GitHub.PullRequest], joint: JointMerge?, base: String?, viewer: String?, branch: String?
    ) -> [Line] {
        var top: [Line] = [], above: Set<Int> = []
        if let joint, let pr = prs.first(where: { $0.number == joint.number }) {
            top = [.heading(String(localized: "Going In"), count: joint.taken.count), .row(.pr(pr))]
            top += joint.taken.map { .part($0, left: false) } + joint.leftOut.map { .part($0, left: true) }
            above = Set([joint.number] + (joint.taken + joint.leftOut).map(\.number))
        } else {
            let ready = ready(prs, base: base)
            if !ready.isEmpty { top = [.ready(ready.count)] + ready.map { .row(.pr($0)) } }
            above = Set(ready.map(\.number))
        }
        let rest = ForgeRows.sections(prs.filter { !above.contains($0.number) }, viewer: viewer, branch: branch)
        return top
            + rest.flatMap { title, part -> [Line] in
                let open = Line.heading(
                    String(localized: "Open (pull requests)", defaultValue: "Open"), count: part.count)
                let heading = title.map { Line.heading($0) } ?? (top.isEmpty ? nil : open)
                return (heading.map { [$0] } ?? []) + part.map { .row(.pr($0)) }
            }
    }

    /// Why a pull request stayed out, and that its agent takes it on once the others are in (`JointMerges.wentIn`).
    func note(_ part: JointMerge.Part) -> String {
        let why =
            part.clash.map { String(localized: "Left out: it changes the same lines as #\(String($0))") }
            ?? String(localized: "Left out: it conflicts with the others")
        guard case .pr(let pr)? = rows.first(where: { Self.number($0) == part.number }), !chats(on: pr).isEmpty else {
            return why
        }
        return String(localized: "\(why). Its agent gets it once the others are in")
    }

    /// Shows the ready ones once more to untick, and has kelpd put the rest together.
    func mergeAll() {
        guard let repoId, !merging else { return }
        let prs = rows.compactMap { if case .pr(let pr) = $0 { pr } else { nil } }
        let ready = Self.ready(prs, base: app.repo(repoId)?.baseBranch), viewer = viewer
        Task {
            guard let picks = await MergeAllSheet.ask(ready, viewer: viewer) else { return }
            (merging, more.busy) = (true, true)
            defer { (merging, more.busy) = (false, false) }
            // The list follows by itself: kelpd reads it again once the joint pull request is made.
            _ = await app.call(GitHubMergeAll(repoId: repoId, prs: picks))
        }
    }
}

/// The ready pull requests once more, before they go in. Yours and those approved are ticked; one by someone else that
/// nobody approved isn't.
@MainActor
final class MergeAllSheet: NSObject {
    let boxes: [NSButton]
    let alert = NSAlert(
        question: String(localized: "Merge these together?"),
        detail: String(localized: "They become one pull request. It goes in when its tests pass."),
        action: String(localized: "Merge"))
    private let prs: [GitHub.PullRequest]
    /// The list scrolls past this height, so the sheet's buttons stay on a small screen.
    private static let tallest: CGFloat = 320

    init(_ prs: [GitHub.PullRequest], viewer: String?) {
        self.prs = prs
        boxes = prs.map { NSButton(checkboxWithTitle: $0.title, target: nil, action: nil) }
        super.init()
        let rows = zip(boxes, prs).map { box, pr in
            let reviewed = PRWork.next(pr, mine: pr.author == viewer) == .merge
            (box.target, box.action, box.state) = (self, #selector(ticked), reviewed ? .on : .off)
            box.lineBreakMode = .byTruncatingTail
            box.toolTip = pr.title
            let row = noted(box, Self.note(pr, reviewed: reviewed))
            row.widthAnchor.constraint(lessThanOrEqualToConstant: Metrics.alertAccessory).isActive = true
            return row
        }
        let list = accessory(NSStackView.column(rows, spacing: Metrics.gapWide))
        alert.accessoryView = list.frame.height > Self.tallest ? list.scrolling(Self.tallest) : list
        ticked()
    }

    private static func note(_ pr: GitHub.PullRequest, reviewed: Bool) -> String {
        guard reviewed else { return String(localized: "#\(String(pr.number)) · by \(pr.author), not approved yet") }
        return pr.checks.passed == 0
            ? String(localized: "#\(String(pr.number)) · no tests")
            : "#\(pr.number) · " + String(localized: "\(pr.checks.passed) tests passed")
    }

    @objc private func ticked() { alert.buttons.first?.isEnabled = picks.count > 1 }

    /// Each with the commit on screen, the one that goes in.
    var picks: [GitHubMergeAll.Pick] {
        zip(prs, boxes).filter { $1.state == .on }.map { .init(number: $0.0.number, head: $0.0.headRefOid ?? "") }
    }

    static func ask(_ prs: [GitHub.PullRequest], viewer: String?) async -> [GitHubMergeAll.Pick]? {
        let sheet = MergeAllSheet(prs, viewer: viewer)
        return await runSheet(sheet.alert) == .alertFirstButtonReturn ? sheet.picks : nil
    }
}
