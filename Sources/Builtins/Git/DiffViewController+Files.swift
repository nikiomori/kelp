// A changed file in a diff that is neither text nor a picture: its size before and after, and opening either version.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

extension DiffViewController {
    /// The row of the file at `path`, which also starts reading the sizes it doesn't have.
    func fileRow(_ path: String) -> NSView {
        let file = diffs.firstIndex { $0.path == path }
        let sides = file.flatMap { PictureSides(file: diffs[$0], live: live) }
        var buttons: [NSButton] = []
        if let old = sides?.old, old != .none {
            buttons.append(TextButton(String(localized: "Open Old")) { [weak self] in self?.open(old, of: path) })
        }
        if let new = sides?.new, new != .none {
            buttons.append(TextButton(String(localized: "Open New")) { [weak self] in self?.open(new, of: path) })
        }
        let icon = app.fileIcons.image((path as NSString).lastPathComponent)
        let view = DiffFileRow(icon: icon, path: path, buttons: buttons)
        if let file { readPictures(file) }
        view.sizes.stringValue = fileSizes(path)
        return view
    }

    /// What has been read so far of the sizes of the file at `path`.
    func fileSizes(_ path: String) -> String {
        guard let diff = diffs.first(where: { $0.path == path }), let sides = PictureSides(file: diff, live: live)
        else { return "" }
        func shown(_ side: PictureSides.Side, old: Bool) -> PictureSide {
            side == .none ? .none : pictures.read[.init(path: path, old: old)]?.shown ?? .waiting
        }
        return DiffFileRow.words(old: shown(sides.old, old: true), new: shown(sides.new, old: false))
    }

    /// The size of a version that is no picture. One that can't be read has none: the row says the rest without it.
    /// Limit: git's version is written out whole to be measured, as a picture's is to be drawn.
    func readSize(_ method: GitPicture) async -> PictureSide {
        do {
            var path = (app.worktree(worktreeId)?.path ?? "") + "/" + method.file
            if method.blob != nil {
                guard let kept = try await app.get(method).path else { return .file(bytes: nil) }
                path = kept
            }
            return .file(bytes: try await app.get(FilesStat(path: path)).bytes)
        } catch {
            guard case .tooBig(let bytes)? = Unopenable(error) else { return .file(bytes: nil) }
            return .file(bytes: bytes)   // git's version is past what Kelp reads, and git said how big it is
        }
    }

    /// Opens the file itself, or git's version of it, which Kelp keeps in a folder of its own, to read only.
    private func open(_ side: PictureSides.Side, of path: String) {
        guard case .blob(let hash) = side else { return openLine(path, nil) }
        Task {
            guard let found = await app.call(version(of: path, hash)) else { return }
            guard let kept = found.path else {
                return Banner.show(String(localized: "Git doesn’t have this version here."), style: .error)
            }
            app.workbench.open(TabURI.file(kept))
        }
    }
}

/// A file's icon and path, its sizes, and its buttons at the row's end.
final class DiffFileRow: NSView {
    let sizes = NSTextField.label("", font: .uiDigits(TextSize.row), color: .secondaryLabelColor)

    init(icon: NSImage, path: String, buttons: [NSButton]) {
        super.init(frame: .zero)
        let picture = NSImageView(image: icon), gap = NSView()
        picture.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        picture.heightAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let name = NSTextField.label(path, font: .ui(TextSize.row), truncation: .byTruncatingMiddle)
        name.toolTip = path
        sizes.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)   // the path gives way first
        let bar = FillStack(views: [picture, name, sizes, gap] + buttons)
        bar.spacing = Metrics.gap
        bar.edgeInsets = NSEdgeInsets(
            top: 0, left: DiffViewController.lockInset, bottom: 0, right: Metrics.gapWide)
        bar.fill = .fillRest
        pin(bar)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// "24 KB, was 22 KB"; a new file has its size alone, and a deleted one the size it was. Nothing until both have
    /// been read, so the words don't change under the eye.
    static func words(old: PictureSide, new: PictureSide) -> String {
        guard old != .waiting, new != .waiting else { return "" }
        func size(_ side: PictureSide) -> String? {
            guard case .file(let bytes?) = side else { return nil }
            return DesignKit.bytes(bytes, file: true)
        }
        switch (size(new), size(old)) {
        case (let now?, let was?): return String(localized: "\(now), was \(was)")
        case (nil, let was?): return String(localized: "was \(was)")
        case (let now, nil): return now ?? ""
        }
    }
}
