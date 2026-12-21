import AppKit
import Core
import DesignKit
import KelpKit

/// The card a file's row shows while the pointer rests on it: the name; its folder, size and when it changed; for a
/// changed file, git's letter and lines and the chat that edited it; and the other branches changing it too. A line
/// with nothing to say is left out, so a plain file's card is two lines. Folders have none.
@MainActor
final class FileCard {
    /// What the card says about one file.
    struct Facts {
        var path: String
        var bytes: Int?, modified: Date?
        /// Git's letter, for a changed file.
        var letter: String?
        /// Git's count of lines, nil for a binary file or one too large to count.
        var lines: (added: Int, removed: Int)?
        /// "edited by Claude Code in Fix login", once the chats are read.
        var who: String?
        /// The other branches that change the file too.
        var also: [String] = []
    }
    /// The file the pointer rests on, with what the panel already knows of it.
    struct Target {
        let worktree: Worktree, path: String
        let change: FileChange?
        let also: [String]
    }

    private let app: AppModel
    private let card = HoverPopover()
    private var shown: String?
    private var reading: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
        card.onClose = { [weak self] in
            self?.reading?.cancel()
            self?.shown = nil
        }
    }

    /// Called when the pointer comes onto a file's row (`target`), or leaves it (nil).
    func hover(_ target: Target?, rect: NSRect, in view: NSView) {
        guard let target else { return card.closeSoon() }
        guard target.path != shown || !card.isShown else { return card.cancel() }
        let known = Task { await facts(target) }
        card.open { [weak self, weak view] in
            let facts = await known.value
            guard !Task.isCancelled, let self, let view, view.window != nil else { return }
            show(target, facts, rect: rect, in: view)
        }
    }

    /// What a stat and git's diff of the file say. Who edited it is read after the card is up (`show`).
    private func facts(_ target: Target) async -> Facts {
        var facts = Facts(path: target.path, also: target.also)
        let stat = await app.quiet(FilesStat(path: target.worktree.path + "/" + target.path))
        facts.bytes = stat?.bytes
        facts.modified = stat?.modified
        guard let change = target.change else { return facts }
        facts.letter = change.badge.0
        if let diff = await app.quiet(GitDiff(id: target.worktree.id, file: target.path))?.first, !diff.binary,
            diff.tooLarge != true
        {
            facts.lines = (diff.additions, diff.deletions)
        }
        return facts
    }

    private func show(_ target: Target, _ facts: Facts, rect: NSRect, in view: NSView) {
        shown = target.path
        let content = FileCardView(facts)
        let controller = NSViewController()
        controller.view = content
        controller.preferredContentSize = content.fittingSize
        card.show(controller, relativeTo: rect, of: view, edge: .minX)
        guard facts.letter != nil else { return }
        reading?.cancel()
        reading = Task { [weak self, weak content, weak controller] in
            guard let who = await self?.editor(target), !Task.isCancelled, let content, let controller else { return }
            var more = facts
            more.who = who
            content.show(more)
            controller.preferredContentSize = content.fittingSize   // the card grows to the line, as the sidebar's do
        }
    }

    /// The chat that last edited the file, read from the transcripts of the chats in its folder (the Work panel's
    /// reader). Nil when none of them did: then it was a terminal, the user, or an agent Kelp can't read.
    private func editor(_ target: Target) async -> String? {
        Self.editedBy(await Self.edits(of: target.path, in: target.worktree, app: app))
    }

    /// Each chat's last edit of `path`, a file of `worktree`.
    static func edits(of path: String, in worktree: Worktree, app: AppModel) async -> [Edit] {
        let own = ownWorktree(worktree.path)
        var edits: [Edit] = []
        let chats = app.sessions.filter { $0.worktreeId == worktree.id && $0.isChat && Session.isAgent($0.agent) }
        for chat in chats {
            guard let work = await app.quiet(SessionWork(id: chat.id, whole: true)) ?? nil,
                let at = lastEdit(work, path: path, worktree: own)
            else { continue }
            edits.append(Edit(agent: app.catalog.name(chat.agent), chat: chat.title.isEmpty ? nil : chat.title, at: at))
        }
        return edits
    }

    // MARK: what the lines say

    struct Edit: Equatable {
        /// `chat` is the chat's title, nil when nobody named it (Kelp's fallback, "Claude Code 2", would only repeat
        /// the agent).
        var agent: String, chat: String?, at: Date
    }

    /// The agent that edited the file in the last minute, so it is the one that saved it just now.
    static func justNow(_ edits: [Edit], now: Date = Date()) -> String? {
        edits.max { $0.at < $1.at }.flatMap { $0.at > now - 60 ? $0.agent : nil }
    }

    /// When `work` last edited `path`, or nil if it never did. A path the agent wrote in a Claude Code worktree under
    /// the project counts only when that worktree is the folder shown (`worktree`, its name).
    static func lastEdit(_ work: AgentWork, path: String, worktree: String?) -> Date? {
        work.places.filter {
            $0.kind == .file && $0.name == path && $0.edits > 0 && ($0.worktree == nil || $0.worktree == worktree)
        }
        .map { $0.last ?? $0.first ?? .distantPast }.max()
    }

    /// The name of a Claude Code worktree (`<project>/.claude/worktrees/<name>`), whose paths an agent working from the
    /// project writes under that name.
    static func ownWorktree(_ path: String) -> String? {
        path.range(of: "/.claude/worktrees/").map { String(path[$0.upperBound...]) }.flatMap {
            $0.contains("/") ? nil : $0
        }
    }

    /// "edited by Codex in Release script", the latest chat named, "and 1 more" for the others; an untitled chat names
    /// only its agent ("edited by Claude Code").
    static func editedBy(_ edits: [Edit]) -> String? {
        guard let last = edits.max(by: { $0.at < $1.at }) else { return nil }
        let others = edits.count - 1
        switch (last.chat, others) {
        case (let chat?, 0): return String(localized: "edited by \(last.agent) in \(chat)")
        case (let chat?, _): return String(localized: "edited by \(last.agent) in \(chat) and \(others) more")
        case (nil, 0): return String(localized: "edited by \(last.agent)")
        case (nil, _): return String(localized: "edited by \(last.agent) and \(others) more")
        }
    }

    /// "Resources · 3.7 MB · modified 2m ago"; a file at the root has no folder in front.
    static func place(_ facts: Facts, now: Date = Date()) -> String {
        let folder = (facts.path as NSString).deletingLastPathComponent
        let modified = facts.modified.map { date in
            let age = now.timeIntervalSince(date)
            let ago = age < 60 ? String(localized: "now") : String(localized: "\(shortSpan(age)) ago")
            return String(localized: "modified \(ago)")
        }
        return [folder.isEmpty ? nil : folder, facts.bytes.map { bytes($0, file: true) }, modified].compactMap { $0 }
            .joined(separator: " · ")
    }

    /// "M +48 −2 · edited by …": the letter in its colour, git's lines (a side with none left out), and who. Nil for an
    /// unchanged file.
    static func change(_ facts: Facts) -> NSAttributedString? {
        guard let letter = facts.letter else { return nil }
        let line = NSMutableAttributedString(
            string: letter,
            attributes: [.font: NSFont.ui(TextSize.micro, weight: .bold), .foregroundColor: NSColor.gitLetter(letter)])
        let plain: [NSAttributedString.Key: Any] = [
            .font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.labelColor
        ]
        if let lines = facts.lines, lines.added + lines.removed > 0 {
            line.append(NSAttributedString(string: " ", attributes: plain))
            line.append(GitFolders.changes(added: lines.added, removed: lines.removed))
        }
        if let who = facts.who { line.append(NSAttributedString(string: " · " + who, attributes: plain)) }
        return line
    }

    /// "Also changed on fix-login", one line per branch.
    static func also(_ facts: Facts) -> [String] {
        facts.also.map { String(localized: "Also changed on \($0)") }
    }
}

/// The card's lines, stacked as `FileCard` says them.
final class FileCardView: NSStackView {
    init(_ facts: FileCard.Facts) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = Metrics.gapTight
        edgeInsets = NSEdgeInsets(
            top: Metrics.popoverInset, left: Metrics.popoverInset, bottom: Metrics.popoverInset,
            right: Metrics.popoverInset)
        widthAnchor.constraint(lessThanOrEqualToConstant: Metrics.popoverWidth + 2 * Metrics.popoverInset).isActive =
            true
        show(facts)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ facts: FileCard.Facts) {
        for view in arrangedSubviews { view.removeFromSuperview() }
        let name = NSTextField.label(
            (facts.path as NSString).lastPathComponent, font: .ui(TextSize.body, weight: .semibold),
            truncation: .byTruncatingMiddle)
        var lines: [NSView] = [name, caption(FileCard.place(facts))]
        if let change = FileCard.change(facts) {
            let field = NSTextField(labelWithAttributedString: change)
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            lines.append(field)
        }
        lines += FileCard.also(facts).map(caption)
        for line in lines {
            addArrangedSubview(line)
            // A stack keeps its side insets only at its hugging priority (250), the same as a label's give, so a card
            // sized to fit ended at its widest line's last letter. The trailing inset is required here, and a line
            // gives way only to the card's widest.
            line.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            line.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Metrics.popoverInset)
                .isActive = true
        }
    }

    private func caption(_ text: String) -> NSTextField {
        NSTextField.label(
            text, font: .ui(TextSize.caption), color: .secondaryLabelColor, truncation: .byTruncatingMiddle)
    }
}
