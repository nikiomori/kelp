// A lock file in a diff: which packages changed, in place of its lines.
import AppKit
import Core
import DesignKit
import KelpKit

extension DiffViewController {
    // MARK: reading

    /// The packages the lock files among `diffs` changed. What was read for the same versions is used again.
    func readLocks(_ diffs: [FileDiff], prints: [String: String]) async -> [String: LockDiffs.Read] {
        let request = diffRequest(), turn = single?.turn, known = locks.read
        var asked: [(path: String, key: String, method: GitPackages)] = [], read: [String: LockDiffs.Read] = [:]
        for diff in diffs where LockFile(path: diff.path) != nil {
            guard let sides = PictureSides(file: diff, live: live) else { continue }
            let key = diff.header + "\n" + (prints[diff.path] ?? "")
            // A file git doesn't hold yet, too large for its lines to come, says nothing in the diff of a change.
            let unknown = diff.tooLarge == true && sides == .init(old: .none, new: .file)
            if !unknown, let same = known[diff.path], same.key == key {
                read[diff.path] = same
                continue
            }
            func blob(_ side: PictureSides.Side) -> String? { if case .blob(let hash) = side { hash } else { nil } }
            let method = GitPackages(
                id: worktreeId ?? "", file: diff.path, old: blob(sides.old), new: blob(sides.new),
                live: sides.new == .file ? true : nil, session: turn?.session ?? request.session,
                turn: turn?.id ?? request.turn)
            asked.append((diff.path, key, method))
        }
        // A file that can't be read shows its lines, which say as much, so a failure is quiet.
        await withTaskGroup(of: (String, LockDiffs.Read)?.self) { group in
            for (path, key, method) in asked {
                group.addTask { [app] in
                    guard let answer = await app.quiet(method) else { return nil }
                    return (path, .init(key: key, changes: answer.changes ?? []))
                }
            }
            for await case let (path, found)? in group { read[path] = found }
        }
        return read
    }

    // MARK: rows

    func lockRow(_ file: Int, _ row: LockRow) -> NSView {
        let diff = diffs[file], changes = locks.changes(diff.path) ?? []
        switch row {
        case .bar(let lines): return lockBar(file, changes, lines: lines)
        case .group(let chosen):
            let manifest = LockFile(path: diff.path)?.manifest ?? ""
            return lockLine([
                NSTextField.label(
                    chosen ? String(localized: "In \(manifest)") : String(localized: "Came with them"),
                    font: .ui(TextSize.caption), color: .secondaryLabelColor)
            ])
        case .package(let change): return packageRow(change, in: changes)
        case .more(let count):
            return lockLine([
                TextButton(String(localized: "Show \(count) More")) { [weak self] in
                    self?.locks.whole.insert(diff.path)
                    self?.rebuildRows()
                }
            ])
        }
    }

    /// How many packages changed, by what happened to them.
    static func lockCounts(_ changes: [PackageChange]) -> String {
        let rehashed = changes.count(where: \.rehashed), added = changes.count { $0.old == nil }
        let removed = changes.count { $0.new == nil }, updated = changes.count - rehashed - added - removed
        return [
            (rehashed, String(localized: "\(rehashed) changed without a new version")),
            (updated, String(localized: "\(updated) updated")), (added, String(localized: "\(added) added")),
            (removed, String(localized: "\(removed) removed"))
        ].filter { $0.0 > 0 }.map(\.1).joined(separator: " · ")
    }

    private func lockBar(_ file: Int, _ changes: [PackageChange], lines: Bool) -> NSView {
        let path = diffs[file].path, gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let show = lines ? String(localized: "Show Packages") : String(localized: "Show Lines")
        var views: [NSView] = [
            NSTextField.label(Self.lockCounts(changes), font: .ui(TextSize.row)), gap,
            TextButton(show) { [weak self] in
                self?.locks.lines.formSymmetricDifference([path])
                self?.rebuildRows()
            }
        ]
        // With its lines shown, each change has its own.
        if !lines, let wid = worktreeId, let staged = hunksStaged(file) {
            views.append(
                TextButton(staged ? String(localized: "Unstage") : String(localized: "Stage")) { [weak self] in
                    guard let self else { return }
                    if staged {
                        fileOp(GitUnstage(id: wid, files: [path]))
                    } else {
                        fileOp(GitStage(id: wid, files: [path]))
                    }
                })
        }
        let bar = FillStack(views: views)
        bar.spacing = Metrics.gap
        bar.edgeInsets = NSEdgeInsets(top: 0, left: Self.lockInset, bottom: 0, right: Metrics.gapWide)
        bar.fill = .diffHunk
        return bar
    }

    private func packageRow(_ change: PackageChange, in changes: [PackageChange]) -> NSView {
        let letter = GitLetter(change.old == nil ? "A" : change.new == nil ? "D" : "M")
        letter.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        let name = NSTextField.label(
            change.name, font: .ui(TextSize.row, weight: .medium), truncation: .byTruncatingMiddle)
        name.toolTip = change.name
        // The versions stand in a column, past the longest name.
        let longest = changes.lazy.map(\.name.count).max() ?? 0
        let wide = min(max(Self.nameColumn, CGFloat(longest) * TextSize.row * 0.6), 2 * Self.nameColumn)
        name.widthAnchor.constraint(equalToConstant: wide).isActive = true
        let versions = change.rehashed ? [change.new] : [change.old, change.new]
        let text = NSMutableAttributedString(
            string: versions.compactMap { $0 }.joined(separator: " → "),
            attributes: [
                .font: NSFont.uiMono(TextSize.row),
                .foregroundColor: change.new == nil ? NSColor.secondaryLabelColor : .labelColor
            ])
        let arrow = (text.string as NSString).range(of: "→")
        if arrow.location != NSNotFound {
            text.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: arrow)
        }
        let version = NSTextField(labelWithAttributedString: text)
        version.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.nameColumn).isActive = true
        var views: [NSView] = [letter, name, version]
        let note =
            change.rehashed
            ? String(localized: "same version, new hash") : change.major ? String(localized: "major version") : nil
        if let note { views.append(NSTextField.label(note, font: .ui(TextSize.row), color: .textOrange)) }
        return lockLine(views)
    }
    private static let nameColumn: CGFloat = 170
    private static let lockInset = Metrics.gapWide + Metrics.gap

    private func lockLine(_ views: [NSView]) -> NSView {
        let line = NSStackView(views: views)
        line.spacing = Metrics.gap
        line.edgeInsets = NSEdgeInsets(top: 0, left: Self.lockInset, bottom: 0, right: Metrics.gapWide)
        return line
    }

    // MARK: comments

    /// What a comment on the whole of `row` is on: a picture, or one package of a lock file, which the comment quotes.
    func wholeRow(_ row: Int) -> (path: String, quote: String, name: String)? {
        if let path = picturePath(row) { return (path, "", path) }
        guard rows.indices.contains(row), case .diff(.lock(let file, .package(let change))) = rows[row],
            diffs.indices.contains(file)
        else { return nil }
        return (diffs[file].path, change.summary, change.name)
    }
}
