import AppKit
import Core
import DesignKit
import KelpKit

/// The list's lines for pull requests and issues: a state glyph, the title on up to two lines, and under it, on one
/// line, the number, what stands out (a conflict, a draft, ready), who, how long ago, and the checks.
@MainActor
enum ForgeRows {
    /// The PRs in the order you act on them: the branch on screen, what waits for your review, yours, and the rest.
    /// There is a heading only where there's more than one part.
    static func sections(_ prs: [GitHub.PullRequest], viewer: String?, branch: String?) -> [(
        String?, [GitHub.PullRequest]
    )] {
        let part = Dictionary(grouping: prs) { pr -> Int in
            if pr.headRefName == branch { return 0 }
            if let viewer, pr.reviewRequests?.contains(viewer) == true { return 1 }
            return pr.author == viewer ? 2 : 3
        }
        let titles = [
            String(localized: "This Branch"), String(localized: "Waiting for Your Review"), String(localized: "Yours"),
            String(localized: "Others")
        ]
        let parts = titles.indices.compactMap { i in part[i].map { (titles[i], $0) } }
        return parts.count == 1 ? [(nil, parts[0].1)] : parts.map { ($0.0, $0.1) }
    }

    /// Open issues in two parts: those assigned to `viewer` first, then the others. One part alone has no heading.
    static func issueSections(_ issues: [GitHub.Issue], viewer: String?) -> [(String?, [GitHub.Issue])] {
        let mine = issues.filter { issue in viewer.map(issue.assignees.contains) ?? false }
        let others = issues.filter { issue in !(viewer.map(issue.assignees.contains) ?? false) }
        guard !mine.isEmpty, !others.isEmpty else { return issues.isEmpty ? [] : [(nil, issues)] }
        return [(String(localized: "Assigned to You"), mine), (String(localized: "Others"), others)]
    }

    /// `task` is the title of the task whose chat worked on the PR's branch, said at the line's end while no `chat`
    /// (`PRChats.view`) shows on a line of its own under it. `merge` opens the ways to merge under the button it's
    /// given; a PR GitHub would merge now shows that button under the pointer. A `joint` pull request says how far it
    /// is instead, and goes in by itself: Merge… is for one that won't, with commits the user hasn't said OK to, or
    /// waiting for a check that never came though all it has passed.
    static func pr(
        _ pr: GitHub.PullRequest, worktree: Bool, unseen: Bool, new: Bool = false, task: String? = nil,
        chat: NSView? = nil, maker: NSAttributedString? = nil, joint: JointMerge? = nil,
        merge: ((NSView) -> Void)? = nil
    ) -> ForgeRowCell {
        let checks = joint?.checks(of: pr) ?? pr.checks
        // What stands out comes right after the number, then the agent that made it, so a narrow panel cuts who and
        // when before them.
        var said = [word("#\(pr.number)")]
        if let joint {
            said.append(going(pr, joint))
        } else {
            if let state = state(pr) { said.append(state) }
            if let maker { said.append(maker) }
            said.append(word(pr.author))
            if let updated = pr.updatedAt.map(CIRunLook.ago), !updated.isEmpty { said.append(word(updated)) }
        }
        // The checks in one mark (`CheckMark`): passed and running are quiet grey; only a failure has a colour.
        let check = CheckMark.State(checks).map { ($0, $0 == .failed ? checks.failed : nil) }
        var tail: NSAttributedString?
        if let task, chat == nil {
            let mark = NSMutableAttributedString(
                attributedString: .signed("checklist", nil, size: TextSize.caption, color: .secondaryLabelColor))
            mark.append(word(" " + task))
            tail = mark
        }
        let isTheirs = joint.map { $0.head != pr.headRefOid || checks.pending > 0 && pr.checks.passed > 0 } ?? true
        // The glyph is grey in every state, its shape telling open, merged and closed apart: colour is for what waits
        // for you, a conflict or a failure.
        return ForgeRowCell(
            symbol: pr.symbol, tint: .secondaryLabelColor, title: pr.title, meta: joined(said), check: check,
            tail: tail, chat: chat, branch: worktree, news: new ? Self.new : unseen ? Self.changed : nil,
            merge: pr.isReady && isTheirs ? merge : nil)
    }

    /// Why a row is bold, in words.
    private static var new: String { String(localized: "New: you haven’t opened it yet") }
    private static var changed: String { String(localized: "Changed since you last opened it") }

    /// The one word for what stands out: orange for what waits for you, full ink for "ready", grey for the rest.
    private static func state(_ pr: GitHub.PullRequest) -> NSAttributedString? {
        if pr.isDraft { return word(String(localized: "draft")) }
        if pr.mergeState == "DIRTY" { return word(String(localized: "conflict"), .textOrange) }
        if pr.reviewDecision == "CHANGES_REQUESTED" {
            return word(String(localized: "changes requested"), .textOrange)
        }
        if pr.isReady { return word(String(localized: "ready (to merge)", defaultValue: "ready"), .labelColor) }
        return pr.reviewDecision == "APPROVED" ? word(String(localized: "approved")) : nil
    }

    /// How far the joint pull request is, or what it waits for.
    private static func going(_ pr: GitHub.PullRequest, _ joint: JointMerge) -> NSAttributedString {
        let checks = joint.checks(of: pr), done = checks.passed + checks.failed
        if checks.pending > 0 {
            return word(String(localized: "tests running, \(done) of \(done + checks.pending)"))
        }
        if checks.failed > 0 { return word(String(localized: "tests failed")) }
        if let state = state(pr), !pr.isReady || pr.headRefOid != joint.head { return state }
        return word(
            pr.reviewDecision == "REVIEW_REQUIRED"
                ? String(localized: "waits for a review") : String(localized: "going in"))
    }

    /// A pull request under the joint one: its number and title, in orange over `note` when it was left out.
    static func part(_ part: JointMerge.Part, note: String?) -> NSView {
        let name = NSTextField.label(
            "#\(part.number) \(part.title)", font: .ui(TextSize.caption),
            color: note == nil ? .labelColor : .textOrange)
        name.toolTip = part.title
        let why = note.map { NSTextField(wrappingLabelWithString: $0) }
        why?.font = .ui(TextSize.caption)
        why?.textColor = .secondaryLabelColor
        why?.isSelectable = false
        why?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView.column([name] + (why.map { [$0] } ?? []), spacing: 0)
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.lineGap,
            left: Metrics.inset + glyph("arrow.triangle.pull").fittingSize.width + Metrics.gapWide,   // under the title
            bottom: Metrics.lineGap, right: 0)
        for line in stack.arrangedSubviews {   // a column keeps its lines from its left edge only
            line.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor, constant: -Metrics.inset)
                .isActive = true
        }
        return stack
    }
    /// How tall that is in a list `width` wide: its words wrap.
    static func partHeight(_ part: JointMerge.Part, note: String?, width: CGFloat) -> CGFloat {
        let made = self.part(part, note: note)
        made.widthAnchor.constraint(equalToConstant: width).isActive = true
        made.layoutSubtreeIfNeeded()
        return made.fittingSize.height.rounded(.up)
    }

    /// `task` is the issue's task line, when it is one: its row says so, or what an agent does with it.
    static func issue(_ issue: GitHub.Issue, working: Bool, new: Bool = false, task: TaskRow? = nil) -> ForgeRowCell {
        var parts = ["#\(issue.number)"]
        if let author = issue.author { parts.append(author) }
        if let updated = issue.updatedAt.map(CIRunLook.ago), !updated.isEmpty { parts.append(updated) }
        if !issue.labels.isEmpty { parts.append(issue.labels.joined(separator: ", ")) }
        if working { parts.append(String(localized: "in work")) }
        if let task, !working {
            parts.append(task.work == .none ? String(localized: "in Tasks") : task.word(nil))
        }
        return ForgeRowCell(
            symbol: "smallcircle.filled.circle", tint: .secondaryLabelColor,
            title: issue.title, meta: joined(parts.map { word($0) }), branch: working, news: new ? Self.new : nil)
    }

    /// A part of the line in its colour, or with none for the caption's grey.
    private static func word(_ text: String, _ color: NSColor? = nil) -> NSAttributedString {
        NSAttributedString(string: text, attributes: color.map { [.foregroundColor: $0] } ?? [:])
    }

    /// "#49 · ada · 3d · conflict": the parts with a dot between them.
    private static func joined(_ parts: [NSAttributedString]) -> NSAttributedString {
        let words = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 { words.append(NSAttributedString(string: " · ")) }
            words.append(part)
        }
        return words
    }

    /// The row's height: a two-line row's 40, a line more when the title takes two at `width`, and a caption's line
    /// more for a `chat` on a line of its own. A `bold` title is wider.
    static func height(title: String, width: CGFloat, bold: Bool = false, chat: Bool = false) -> CGFloat {
        sizer.font = .ui(TextSize.row, weight: bold ? .news : .regular)
        sizer.stringValue = title
        let line = TextSize.of(16)
        let lines = min(
            2,
            max(
                1,
                (sizer.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000))
                    .height ?? line) / line
            ).rounded())
        let chatLine =
            chat ? (NSLayoutManager().defaultLineHeight(for: .ui(TextSize.caption)) + Metrics.lineGap).rounded(.up) : 0
        return TextSize.of(Metrics.rowTwoLine) + (lines - 1) * line + chatLine
    }
    private static let sizer = NSTextField(wrappingLabelWithString: "")

    static func glyph(_ symbol: String) -> NSImageView {
        let icon = NSImageView(image: .symbol(symbol))
        icon.symbolConfiguration = .chrome(Metrics.iconLarge)
        return icon
    }

    /// The list's small button (Merge…, Merge All…), which `press` is given, for a menu to open under it.
    static func button(_ title: String, _ press: @escaping (NSView) -> Void) -> NSButton {
        weak var button: NSButton?
        let made = ClosureButton(title: title) { if let button { press(button) } }
        made.bezelStyle = .push
        made.controlSize = .mini
        made.font = .ui(TextSize.caption)
        button = made
        return made
    }
    /// The room the title gives up beside it in a row: the glyph's column and the insets.
    static let titleMargin: CGFloat = 2 * Metrics.inset + Metrics.iconLarge + Metrics.gapWide + 12
}

extension JointMerge {
    /// The joint pull request's checks. GitHub names them one by one, so those it hasn't named yet count as running,
    /// or its row would say "going in" before the first has begun.
    func checks(of pr: GitHub.PullRequest) -> GitHub.PullRequest.Checks {
        var said = pr.checks
        let named = said.passed + said.failed + said.pending
        if said.failed == 0, pr.headRefOid == head { said.pending += max(0, checks.count - named) }
        return said
    }
}

/// One pull request or issue in the list.
@MainActor
final class ForgeRowCell: NSView, Hoverable {
    /// A pull request's checks: their mark, and how many failed.
    typealias Check = (state: CheckMark.State, count: Int?)
    private let name: NSTextField
    /// Merge…, at the end of the line under the title while the pointer is on a PR that can go in.
    private(set) var mergeButton: NSButton?
    /// What the row was drawn from besides its item (`TasksViewController.facts`).
    var facts: [AnyHashable?]?

    /// Keeps the line's words clear of Merge… while it shows.
    private var roomForMerge: NSLayoutConstraint?

    func setHover(_ on: Bool) {
        mergeButton?.isHidden = !on
        roomForMerge?.isActive = on
    }

    /// A wrapping label wraps at the width it was last told, so it is told again once the row has its own width.
    override func layout() {
        super.layout()
        guard abs(name.preferredMaxLayoutWidth - name.bounds.width) > 0.5 else { return }
        name.preferredMaxLayoutWidth = name.bounds.width
        super.layout()
    }

    /// `meta` is the line under the title; a pull request's `check` follows it, then its `tail` (the task it is of),
    /// then Merge… when there is a `merge`. A `chat` on the pull request has a line of its own under that. `news` says
    /// what is new about the item, whose title is then bold; the row's tooltip and VoiceOver say it in those words.
    init(
        symbol: String, tint: NSColor, title: String, meta: NSAttributedString, check: Check? = nil,
        tail: NSAttributedString? = nil, chat: NSView? = nil, branch: Bool, news: String?,
        merge: ((NSView) -> Void)? = nil
    ) {
        let icon = ForgeRows.glyph(symbol)
        icon.contentTintColor = tint
        name = NSTextField(wrappingLabelWithString: title)
        super.init(frame: .zero)
        name.font = .ui(TextSize.row, weight: news != nil ? .news : .regular)
        name.maximumNumberOfLines = 2
        name.cell?.truncatesLastVisibleLine = true   // it wraps by word, and an ellipsis ends the second line
        name.isSelectable = false
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var line: [NSView] = [Self.caption(meta)]
        if let check {
            let mark = CheckMark(check.state)
            line.append(mark)
            if let count = check.count {
                let failed = NSTextField.label("\(count)", font: .uiDigits(TextSize.caption), color: .textRed)
                failed.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
                line.append(failed)
            }
        }
        if let tail { line.append(Self.caption(tail)) }
        if branch {
            let mark = NSImageView(image: .symbol("arrow.triangle.branch", size: Metrics.iconSmall))
            mark.symbolConfiguration = .chrome(Metrics.iconSmall)
            mark.contentTintColor = .secondaryLabelColor
            mark.toolTip = String(localized: "Has a folder in Kelp")
            line.insert(mark, at: 0)
        }
        let under = NSStackView(views: line)
        under.spacing = Metrics.gapTight
        let text = NSStackView(views: [name, under] + (chat.map { [$0] } ?? []))
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = Metrics.lineGap
        let row = NSStackView(views: [icon, text])
        row.alignment = .top
        row.spacing = Metrics.gapWide
        row.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        toolTip = news
        if news != nil { setAccessibilityHelp(news) }
        // The lines stand in the middle of the row, as a tracker's task's do in the same list.
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        if let merge { addMerge(merge, beside: under) }
    }

    /// Merge… at the end of the line under the title, over the row rather than in the line: it is taller than the
    /// line, which grew and lifted the title under the pointer. The line's words give way to it while it shows.
    private func addMerge(_ merge: @escaping (NSView) -> Void, beside line: NSView) {
        let made = ForgeRows.button(String(localized: "Merge…"), merge)
        made.isHidden = true
        mergeButton = made
        made.translatesAutoresizingMaskIntoConstraints = false
        addSubview(made)
        NSLayoutConstraint.activate([
            made.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.inset),
            made.centerYAnchor.constraint(equalTo: line.centerYAnchor)
        ])
        roomForMerge = line.trailingAnchor.constraint(lessThanOrEqualTo: made.leadingAnchor, constant: -Metrics.gap)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A part of the line under the title: caption, in its words' colours or the caption's grey, giving way first.
    private static func caption(_ text: NSAttributedString) -> NSTextField {
        let words = NSMutableAttributedString(attributedString: text)
        let all = NSRange(location: 0, length: words.length)
        // Styled text wraps in a label unless its paragraph says to cut: the words stay on one line.
        words.addAttributes(
            [.font: NSFont.ui(TextSize.caption), .paragraphStyle: NSParagraphStyle.truncatingTail], range: all)
        words.enumerateAttribute(.foregroundColor, in: all) { value, range, _ in
            if value == nil { words.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range) }
        }
        let label = NSTextField(labelWithAttributedString: words)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}
