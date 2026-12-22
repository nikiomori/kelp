// The pictures in a diff: which row shows what, and reading them as their rows come on screen.
import AppKit
import Core
import DesignKit
import KelpKit

extension DiffViewController {
    /// Whether the new side of what's shown is the folder itself, not what git keeps.
    private var live: Bool {
        if let single { return single.commit == nil && (single.source == .uncommitted || single.source == .unstaged) }
        return sourcePicked == .uncommitted || sourcePicked == .unstaged
    }

    /// The path of the picture `row` shows, or nil for any other row.
    func picturePath(_ row: Int) -> String? {
        guard rows.indices.contains(row), case .diff(.picture(let file)) = rows[row], diffs.indices.contains(file)
        else { return nil }
        return diffs[file].path
    }

    /// What the file's row shows of what has been read so far.
    private func pictureContent(_ file: Int) -> DiffPictureView.Content {
        let diff = diffs[file], sides = PictureSides(diff, live: live)
        func shown(_ side: PictureSides.Side?, old: Bool) -> PictureSide {
            guard let side, side != .none else { return .none }
            return pictures.read[.init(path: diff.path, old: old)]?.shown ?? .waiting
        }
        return .init(
            path: diff.path, old: shown(sides?.old, old: true), new: shown(sides?.new, old: false),
            sideBySide: sideBySide, split: pictures.split[diff.path] ?? 0.5)
    }

    func pictureHeight(_ file: Int) -> CGFloat {
        guard diffs.indices.contains(file) else { return Self.lineHeight }
        let content = pictureContent(file)
        return PicturePlan(
            old: content.old, new: content.new, sideBySide: content.sideBySide, width: table.bounds.width
        ).height
    }

    /// The file's row, which also starts reading what it doesn't have.
    func pictureRow(_ file: Int) -> NSView {
        let view = DiffPictureView(), path = diffs[file].path
        view.content = pictureContent(file)
        view.onSplit = { [weak self] in self?.pictures.split[path] = $0 }
        view.onPick = { [weak self] in
            guard let self, let row = rows.indices.first(where: { self.picturePath($0) == path }) else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            view.window?.makeFirstResponder(table)
        }
        readPictures(file)
        return view
    }

    /// ← and → move the selected picture's divider.
    func nudgePicture(_ steps: Int) -> Bool {
        guard picturePath(table.selectedRow) != nil else { return false }
        return pictureView(table.selectedRow)?.nudge(steps) ?? false
    }
    private func pictureView(_ row: Int) -> DiffPictureView? {
        table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DiffPictureView
    }

    // MARK: reading

    private func readPictures(_ file: Int) {
        let diff = diffs[file]
        guard let sides = PictureSides(diff, live: live) else { return }
        for (side, old) in [(sides.old, true), (sides.new, false)] {
            let slot = DiffPictures.Slot(path: diff.path, old: old), key: String, blob: String?
            switch side {
            case .none: continue
            case .blob(let hash): (key, blob) = (hash, hash)
            case .file:
                let path = (app.worktree(worktreeId)?.path ?? "") + "/" + diff.path
                follow(path, shows: diff.path)
                (key, blob) = ("file " + (app.latest(FileEvent.self, path)?.stamp ?? ""), nil)
            }
            let known = pictures.read[slot]
            // A picture let go to save memory is read again.
            guard known?.key != key || known?.shown.picture.map({ $0.image == nil }) == true else { continue }
            guard pictures.reading[slot] != key else { continue }
            pictures.reading[slot] = key
            let turn = single?.turn, request = diffRequest()
            let method = GitPicture(
                id: worktreeId ?? "", file: diff.path, blob: blob, session: turn?.session ?? request.session,
                turn: turn?.id ?? request.turn)
            Task {
                let shown = await readPicture(method, old: old)
                // Another source or a newer version was asked for meanwhile, whose own read shows it.
                guard pictures.reading[slot] == key else { return }
                pictures.reading[slot] = nil
                pictures.keep(.init(key: key, shown: shown), in: slot)
                refreshPicture(diff.path)
            }
        }
    }

    private func readPicture(_ method: GitPicture, old: Bool) async -> PictureSide {
        let answer = await app.tryCall(method)
        guard let path = answer.value?.path else {
            guard answer.value?.missing == .lfs else {
                return .missing(answer.error ?? String(localized: "This picture can’t be shown."))
            }
            if let host = app.worktree(worktreeId).flatMap({ Remotes(home: Paths.root).of($0.path) })?.host {
                return .missing(String(localized: "The picture isn’t on \(host) (Git LFS)."))
            }
            return .missing(
                old
                    ? String(localized: "The old picture isn’t on this Mac (Git LFS).")
                    : String(localized: "The new picture isn’t on this Mac (Git LFS)."))
        }
        let picture = await Task.detached { FileManager.default.contents(atPath: path).flatMap(DiffPicture.init) }.value
        return picture.map(PictureSide.picture) ?? .missing(String(localized: "This picture can’t be shown."))
    }

    /// Puts what was just read into the picture's row, if the diff still has one.
    private func refreshPicture(_ path: String) {
        guard let row = rows.indices.first(where: { picturePath($0) == path }),
            case .diff(.picture(let file)) = rows[row]
        else { return }
        NSAnimationContext.still { table.noteHeightOfRows(withIndexesChanged: [row]) }
        pictureView(row)?.content = pictureContent(file)
    }

    /// Follows the file at `path`, because git's status says nothing when an image already changed is written again.
    private func follow(_ path: String, shows picture: String) {
        guard pictures.followed.insert(path).inserted else { return }
        pictureFiles.keys = pictures.followed
        track(owner: self) { [app] in
            app.latest(FileEvent.self, path)?.stamp
        } changed: { [weak self] _ in
            guard let self, let row = rows.indices.first(where: { self.picturePath($0) == picture }),
                pictureView(row) != nil, case .diff(.picture(let file)) = rows[row]
            else { return }
            readPictures(file)
        }
    }

    /// Forgets the pictures of another source or workspace, which may have other ones at the same paths.
    func forgetPictures() {
        let followed = pictures.followed   // still tracked; a second track would read each change twice
        pictures = DiffPictures()
        pictures.followed = followed
    }
}
