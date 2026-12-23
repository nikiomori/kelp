import AppKit
import Core
import DesignKit
import KelpKit

/// Comments under their lines. The user's own is its words alone while a chat beside takes it into its field. A
/// reviewer agent's findings are picked from: each open one has a box that says whether Send to Agent sends it; Space
/// flips the box on the selected comment. "Fix This One" sends that comment alone, and "Dismiss" resolves it.
extension DiffViewController {
    /// Whether the comment waits in the field of a chat, so its card has no buttons to send it.
    private func waits(_ comment: DiffComment) -> Bool { hasField && comment.author == nil && comment.state == .open }

    /// A comment's words, with who left it, and what became of it once it isn't open.
    private func words(_ comment: DiffComment) -> NSAttributedString {
        let ink: [NSAttributedString.Key: Any] = [.font: NSFont.ui(TextSize.body), .foregroundColor: NSColor.labelColor]
        let grey = ink.merging([.foregroundColor: NSColor.secondaryLabelColor]) { $1 }
        let words = NSMutableAttributedString(string: comment.author.map { "\($0): " } ?? "", attributes: grey)
        words.append(NSAttributedString(string: comment.text, attributes: ink))
        if let word = Self.stateWord(comment.state) {
            words.append(NSAttributedString(string: "  " + word, attributes: grey))
        }
        return words
    }

    /// The width a card's words wrap at.
    private var cardWords: CGFloat {
        max(Metrics.numberField, min(Metrics.commentCard, table.bounds.width - Self.codeIndent - Metrics.gapWide))
            - 2 * Metrics.chatGap
    }

    func commentHeight(_ comment: DiffComment) -> CGFloat {
        let tall = words(comment).boundingRect(
            with: NSSize(width: cardWords - 2 * Metrics.lineGap, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height.rounded(.up)
        let buttons = comment.state == .open && !waits(comment) ? TextSize.of(Metrics.control) + Metrics.gap : 0
        return tall + buttons + 2 * (Metrics.gapWide + Self.cardGap)
    }

    func commentRow(_ diffComment: DiffComment) -> NSView {
        let text = NSTextField(wrappingLabelWithString: "")
        text.attributedStringValue = words(diffComment)
        text.preferredMaxLayoutWidth = cardWords
        text.setAccessibilityLabel(String(localized: "Comment") + ": " + text.stringValue)
        guard diffComment.state == .open, !waits(diffComment) else { return card(text).row }
        let box = ClosureButton(title: "") { [weak self] in self?.flip(diffComment.id) }
        box.setButtonType(.switch)
        box.state = notes.skipped.contains(diffComment.id) ? .off : .on
        box.toolTip = String(localized: "Send to Agent with the others")
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [
            box, gap, TextButton(String(localized: "Fix This One")) { [weak self] in self?.send([diffComment.id]) },
            TextButton(String(localized: "Dismiss")) { [weak self] in
                self?.fileOp(CommentSetState(id: diffComment.id, state: "resolved"))
            }
        ])
        buttons.spacing = Metrics.gap
        let content = NSStackView(views: [text, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = Metrics.gap
        buttons.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return card(content).row
    }

    /// What a comment's row says of a comment that is no longer open: "sent" or "resolved".
    static func stateWord(_ state: DiffComment.State) -> String? {
        switch state {
        case .open: nil
        case .sent: String(localized: "sent", comment: "A review comment that was sent to the agent")
        case .resolved: String(localized: "resolved", comment: "A review comment that was dismissed or fixed")
        }
    }

    /// Space on a selected comment puts it in or out of what Send to Agent sends.
    func flipSelectedComment() -> Bool {
        guard rows.indices.contains(table.selectedRow), case .comment(let comment) = rows[table.selectedRow],
            comment.state == .open
        else { return false }
        flip(comment.id)
        return true
    }

    private func flip(_ id: String) {
        if notes.skipped.contains(id) { notes.skipped.remove(id) } else { notes.skipped.insert(id) }
        if let index = rows.firstIndex(where: { if case .comment(let comment) = $0 { comment.id == id } else { false } }
        ) {
            table.reloadData(forRowIndexes: [index], columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }
    }

    /// The ids of the open comments that are still ticked, without those a chat's field holds.
    var picked: [String] {
        notes.saved.filter { $0.state == .open && !notes.skipped.contains($0.id) && !waits($0) }.map(\.id)
    }

    @objc func sendComments() { send(picked) }

    func send(_ ids: [String]) {
        guard let wid = worktreeId else { return }
        guard !ids.isEmpty else {
            status.stringValue = String(localized: "No open comments ticked")
            return
        }
        Task {
            guard let sid = await pickAgentSession(wid) else { return }
            // On failure the banner says why.
            guard let count = await app.call(CommentSend(id: wid, session: sid, only: ids)) else { return }
            status.stringValue = String(localized: "Sent \(count) comments to agent")
            await load()
        }
    }
}
