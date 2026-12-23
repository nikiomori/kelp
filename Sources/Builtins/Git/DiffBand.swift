import AppKit
import Core
import DesignKit
import KelpKit

/// A file's band across the review: its chevron, name, folder and counts, then Stage under the pointer and Viewed. A
/// file marked viewed folds and goes grey.
extension DiffViewController {
    func isFolded(_ path: String) -> Bool {
        guard find.needle.isEmpty else { return false }   // find looks through every file
        return folds[path] ?? diffs.first { $0.path == path }.map(viewed.has) ?? false
    }

    private func fold(_ path: String) {
        folds[path] = !isFolded(path)
        placeRows()
        reloadKeepingDraft()
    }

    /// Puts the rows built on screen, without those of the folded files.
    func placeRows() {
        rows = DiffRows.folding(allRows) { self.isFolded($0) }
        placeDraft()
    }

    /// The room over and under a band: the end of the changes before it and the start of its own. None between bands.
    func bandRoom(_ row: Int) -> (top: CGFloat, bottom: CGFloat) {
        func isBand(_ row: Int) -> Bool {
            guard rows.indices.contains(row) else { return true }
            if case .diff(.file) = rows[row] { return true }
            return false
        }
        return (isBand(row - 1) ? 0 : Metrics.gapWide, isBand(row + 1) ? 0 : Metrics.gap)
    }

    func bandRow(_ row: Int, _ path: String, added: Int, removed: Int) -> NSView {
        let view = NSView(), room = bandRoom(row)
        view.pin(
            fileBand(path, added: added, removed: removed),
            inset: NSEdgeInsets(top: room.top, left: 0, bottom: room.bottom, right: 0))
        return view
    }

    func fileBand(_ path: String, added: Int, removed: Int) -> FillStack {
        let index = diffs.firstIndex { $0.path == path }, folded = isFolded(path)
        let seen = index.map { viewed.has(diffs[$0]) } ?? false
        let words = folded ? String(localized: "Show Changes") : String(localized: "Hide Changes")
        let chevron = IconButton(.symbol(folded ? "chevron.right" : "chevron.down", words), tip: words) {
            [weak self] in self?.fold(path)
        }
        chevron.symbolConfiguration = .chrome(Metrics.iconTiny)
        let folder = (path as NSString).deletingLastPathComponent
        let name = NSTextField.label(
            (path as NSString).lastPathComponent, font: .ui(TextSize.body, weight: seen ? .regular : .semibold),
            color: seen ? .secondaryLabelColor : .labelColor, truncation: .byTruncatingMiddle)
        let place = NSTextField.label(
            folder, font: .ui(TextSize.body), color: .secondaryLabelColor, truncation: .byTruncatingHead)
        place.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        name.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = FillStack(views: [
            chevron, name, place,
            NSTextField(labelWithAttributedString: GitFolders.changes(added: added, removed: removed)),
            gap
        ])
        if let index {
            stack.addArrangedSubview(HoverStack(views: stageButtons(index)))
            if single == nil { stack.addArrangedSubview(viewedBox(index)) }
        }
        stack.spacing = Metrics.gapWide
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.gap, bottom: 0, right: Metrics.gap)
        stack.fill = .fillRest
        stack.toolTip = path
        return stack
    }

    /// Stage or Unstage for a whole file; its one hunk's buttons when it has one.
    private func stageButtons(_ file: Int) -> [NSView] {
        if diffs[file].hunks.count == 1 { return hunkButtons(file: file, hunk: 0) }
        guard let wid = worktreeId, let staged = hunksStaged(file) else { return [] }
        let path = diffs[file].path
        return [
            staged
                ? TextButton(String(localized: "Unstage")) { [weak self] in
                    self?.fileOp(GitUnstage(id: wid, files: [path]))
                }
                : TextButton(String(localized: "Stage")) { [weak self] in
                    self?.fileOp(GitStage(id: wid, files: [path]))
                }
        ]
    }

    /// Stage or Unstage for a hunk, and Discard where the hunks shown are the unstaged diff's, the one it works on.
    func hunkButtons(file: Int, hunk: Int) -> [NSView] {
        guard let staged = hunksStaged(file) else { return [] }
        func button(_ title: String, _ action: Selector) -> NSButton {
            let button = TextButton(title, target: self, action: action)
            button.tag = file * 10000 + hunk
            return button
        }
        let unstaged = single.map { $0.source == .unstaged && $0.commit == nil } ?? (sourcePicked == .unstaged)
        return (unstaged ? [button(String(localized: "Discard"), #selector(discardHunk(_:)))] : [])
            + [button(staged ? String(localized: "Unstage") : String(localized: "Stage"), #selector(hunkAction(_:)))]
    }
}

/// Buttons of a diff's row that show while the pointer is on the row. They keep their place, and VoiceOver finds them.
final class HoverStack: NSStackView {
    convenience init(views: [NSView]) {
        self.init(frame: .zero)
        views.forEach(addArrangedSubview)
        spacing = Metrics.gap
        alphaValue = 0
    }
    func show(_ shown: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(shown ? Motion.fast : Motion.hoverOut)
            animator().alphaValue = shown ? 1 : 0
        }
    }
}
