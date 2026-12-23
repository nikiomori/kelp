import AppKit
import Core
import DesignKit
import KelpKit

/// What Viewed keeps: the marks, each file's print, and the write under way.
struct ViewedMarks {
    /// The files marked as read, each with the print its diff had then.
    var marks: [String: String] = [:]
    /// Each file's print (`ViewedFiles.print`), made with its rows off the main thread because a big diff hashes
    /// slowly.
    var prints: [String: String] = [:]
    /// The last write of `marks`. Each write waits for the one before, so quick clicks land in order.
    var write: Task<Void, Never>?

    func has(_ diff: FileDiff) -> Bool { ViewedFiles.viewed(diff, in: marks, printed: prints[diff.path]) }
}

/// A file of the review marked as read, as with GitHub's "Viewed". Its band has a circle for it at the end, the
/// file folds, and the tip of "3 files" says how many are left. A file an agent changed after it was marked comes back
/// unread (`ViewedFiles`).
extension DiffViewController {
    func readViewed() {
        viewed.marks = worktreeId.map { ViewedFiles.read(app.uiState.strings(ViewedFiles.key($0))) } ?? [:]
    }

    /// "Viewed" and its circle, filled once the file is.
    func viewedBox(_ row: Int) -> NSButton {
        let seen = viewed.has(diffs[row])
        let box = PointerButton(frame: .zero)
        box.setButtonType(.toggle)
        box.title = String(localized: "Viewed")
        box.font = .ui(TextSize.row)
        box.contentTintColor = .secondaryLabelColor
        box.image = .symbol(seen ? "checkmark.circle.fill" : "circle", "")
        box.alternateImage = box.image
        box.symbolConfiguration = .chrome()
        box.imagePosition = .imageTrailing
        box.imageHugsTitle = true
        box.padding = Metrics.gap
        box.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.control)).isActive = true
        box.tag = row
        box.target = self
        box.action = #selector(toggleViewed(_:))
        box.setAccessibilityRole(.checkBox)
        box.setContentHuggingPriority(.required, for: .horizontal)   // the path takes the room, not the box
        box.state = seen ? .on : .off
        return box
    }

    @objc private func toggleViewed(_ button: NSButton) {
        guard let wid = worktreeId, diffs.indices.contains(button.tag) else { return }
        let entries = ViewedFiles.marking(diffs[button.tag], button.state == .on, in: viewed.marks, diffs: diffs)
        viewed.marks = ViewedFiles.read(entries)
        folds[diffs[button.tag].path] = nil   // a file folds as it's marked, and opens again
        placeRows()
        reloadKeepingDraft()
        filesPop.toolTip = filesTip()
        viewed.write = Task { [app, before = viewed.write] in
            await before?.value
            _ = await app.uiState.save(ViewedFiles.key(wid), .array(entries.map(JSONValue.string)))
        }
    }

    /// "1 of 3 left · 2 open comments", under the pointer on "3 files".
    func filesTip() -> String? {
        let left = diffs.count { !viewed.has($0) }, open = notes.saved.count { $0.state == .open }
        let parts = [
            left < diffs.count ? String(localized: "\(left) of \(diffs.count) left") : nil,
            open > 0 ? String(localized: "\(open) open comments") : nil
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
