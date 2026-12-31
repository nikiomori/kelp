import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// Makes the paths agents print useful. ⌘-click opens a path at its line, and resting the pointer on a path shows the
/// file: its changed lines when it has changes, the lines around the line named, the picture, or a document's first
/// page.
@MainActor
enum TerminalPaths {
    /// Turns a path an agent printed ("Sources/App.swift:12:5", "~/x.md", or "a/src/x.ts" from a diff) into an existing
    /// file and its line, looked up from `cwd`, or from the one folder in `elsewhere` (the other projects) that has the
    /// file, since an agent may name another project's files.
    /// It stats files, so it may run off the main thread.
    nonisolated static func resolve(
        _ token: String, cwd: String, elsewhere: [String] = []
    ) -> (path: String, line: Int?)? {
        guard !token.contains("://") || token.hasPrefix("file://") else { return nil }   // Ghostty opens URLs itself
        let (named, line) = split(token)
        let raw = (named as NSString).expandingTildeInPath
        guard raw.contains("/") || raw.contains(".") else { return nil }   // a word, not a path
        for candidate in [raw, raw.hasPrefix("a/") || raw.hasPrefix("b/") ? String(raw.dropFirst(2)) : nil].compactMap({
            $0
        }) {
            if let existing = file(candidate, in: cwd) { return (existing, line) }
        }
        let found = raw.hasPrefix("/") ? [] : Set(elsewhere.compactMap { file(raw, in: $0) })
        return found.count == 1 ? found.first.map { ($0, line) } : nil   // a file found in two projects is ambiguous
    }

    /// What ⌘-click opens of `tokens` (the readings of a word in the terminal), as the pill under ⌘ shows it: the file
    /// and its line. Nil when none is a file here; a remote project's path isn't looked up on its host for this.
    /// It stats files, so it may run off the main thread.
    /// A folder shows as itself with a "/" after it, and "· Show in Files" when it is in `project`, the folder of the
    /// project on screen, which Files shows.
    nonisolated static func shown(
        _ tokens: [String], cwd: String, elsewhere: [String] = [], project: String? = nil
    ) -> String? {
        if let found = tokens.lazy.compactMap({ resolve($0, cwd: cwd, elsewhere: elsewhere) }).first {
            return (found.path as NSString).abbreviatingWithTildeInPath + (found.line.map { ":\($0)" } ?? "")
        }
        guard let dir = tokens.lazy.compactMap({ folder($0, cwd: cwd, elsewhere: elsewhere) }).first else { return nil }
        let name = (dir as NSString).abbreviatingWithTildeInPath + "/"
        return inside(dir, project) ? String(localized: "\(name) · Show in Files") : name
    }

    /// Returns the path when it is a regular file, not a folder, a pipe or a device, because reading a pipe or a device
    /// to preview it would block.
    private nonisolated static func file(_ path: String, in dir: String) -> String? {
        entry(path, in: dir, kind: S_IFREG)
    }
    /// Returns the path when it is of `kind` (`S_IFREG`, `S_IFDIR`), looked up from `dir`.
    nonisolated static func entry(_ path: String, in dir: String, kind: mode_t) -> String? {
        let abs = path.hasPrefix("/") ? path : (dir as NSString).appendingPathComponent(path)
        var st = stat()
        return stat(abs, &st) == 0 && st.st_mode & S_IFMT == kind ? (abs as NSString).standardizingPath : nil
    }

    /// Opens a path on ⌘-click in Kelp at its line, in the tab that already shows the file if there is one. ⌥⌘-click
    /// shows it in the Finder. The file is never opened with its app, because a program printed the path, and a
    /// .command file (or any script) would run, from a cloned repo, without Gatekeeper's check. `folder`: on a host,
    /// the folder there the terminal's shell is in (`openOnHost`). A file opens in the pane on the right of `session`'s
    /// (`Workbench.open(_:rightOf:)`). A folder opens as `openFolder` says, on this Mac only.
    static func open(
        _ token: String, cwd: String, elsewhere: [String] = [], workspace: String? = nil, folder: String? = nil,
        session: String? = nil, flags: NSEvent.ModifierFlags, in app: AppModel
    ) -> Bool {
        guard let found = resolve(token, cwd: cwd, elsewhere: elsewhere) else {
            if host(cwd) == nil, let dir = Self.folder(token, cwd: cwd, elsewhere: elsewhere) {
                openFolder(dir, flags: flags, in: app)
                return true
            }
            return openOnHost(token, cwd: cwd, folder: folder, workspace: workspace, session: session, in: app)
        }
        if flags.contains(.option) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: found.path)])
            return true
        }
        app.workbench.open(TabURI.file(found.path, line: found.line), rightOf: session)
        return true
    }

    /// Splits a printed path into the path and its line: "file://" taken off, then the "." that ends a sentence
    /// (Ghostty's links take it) and the "@" of an agent's mention ("@src/x.ts"), then ":12:5" after the path.
    nonisolated static func split(_ token: String) -> (path: String, line: Int?) {
        var text = token.hasPrefix("file://") ? (URL(string: token)?.path ?? token) : token
        while let trailing = text.last, ".:;!?".contains(trailing) { text.removeLast() }
        if text.hasPrefix("@") { text.removeFirst() }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        return (String(parts.first ?? ""), parts.count > 1 ? Int(parts[1]) : nil)
    }
}

extension TerminalPaths {
    /// In a remote project's terminal, a path names a file on the host: relative to the folder the terminal's shell is
    /// in there (`folder`, else the project's folder), from the home ("~/x"), or by its full path. The file opens once
    /// the project's file list contains it (the list is asked of the host, which a click may do), and its tab reads the
    /// file from the host. A file outside the project's folder (a test's screenshot in /tmp) is copied to this Mac
    /// first, and its tab shows the copy. Hovering never previews such a path, because the preview reads the file on
    /// this Mac.
    static func openOnHost(
        _ token: String, cwd: String, folder: String? = nil, workspace: String?, session: String? = nil,
        in app: AppModel
    ) -> Bool {
        fileOnHost(token, cwd: cwd, folder: folder, workspace: workspace, in: app) {
            app.workbench.open(TabURI.file($0, line: $1), rightOf: session)
        }
    }

    /// Finds the file `token` names in a remote project's terminal and gives `then` its path on this Mac and its line:
    /// the project's file by its path in the project's folder here, once the project's file list has it, or a file
    /// elsewhere on the host, copied here. A relative path is read from `folder` first, the folder the terminal's shell
    /// is in on the host, then from the project's folder (a diff's paths). Returns false when `token` names no file on
    /// a host; a banner says when the host hasn't it.
    static func fileOnHost(
        _ token: String, cwd: String, folder: String? = nil, workspace: String?, in app: AppModel,
        then: @escaping @MainActor (String, Int?) async -> Void
    ) -> Bool {
        guard let workspace, let remote = host(cwd) else { return false }
        // Limit: a project whose folder there is written from the home ("~/app") doesn't match the shell's full folder,
        // so its files read from that folder are copied here instead of opening from the project.
        let readings = [inFolder(token, folder), token].compactMap { $0 }
        let inProject = readings.compactMap { onHost($0, root: remote.path) }
        guard let first = inProject.first else {
            guard let (path, line) = readings.lazy.compactMap(elsewhere).first else { return false }
            Task {
                let fetch = FilesFetch(path: path, worktreeId: workspace)
                guard let copy = await HostCopy.fetch(fetch, from: remote.host, in: app) else { return }
                await then(copy, line)
            }
            return true
        }
        Task {
            let listed = await app.quiet(FilesList(id: workspace)) ?? []
            guard let (path, line) = inProject.first(where: { listed.contains($0.path) }) else {
                return Banner.show(String(localized: "No file “\(first.path)” in \(remote.host):\(remote.path)."))
            }
            await then(cwd + "/" + path, line)
        }
        return true
    }

    /// Returns a relative path as the terminal's shell reads it in `folder`, its folder on the host: a full path there,
    /// "../" climbing out of the folder. Nil without a full folder, and for a word, a full path or one from the home
    /// ("~/x"), which need no folder.
    static func inFolder(_ token: String, _ folder: String?) -> String? {
        let (path, line) = split(token)
        guard let folder, folder.hasPrefix("/"), path.contains("/") || path.contains("."), !path.hasPrefix("/"),
            !path.hasPrefix("~")
        else { return nil }
        var kept: [Substring] = []
        for part in (folder + "/" + path).split(separator: "/") where part != "." {
            if part == ".." { _ = kept.popLast() } else { kept.append(part) }
        }
        return "/" + kept.joined(separator: "/") + (line.map { ":\($0)" } ?? "")
    }

    /// Returns a token as a path relative to `root`, the project's folder on its host. The token may be relative to
    /// that folder (a diff's "a/…" too) or a full path under it. Returns nil for a word, a path elsewhere, or a path
    /// that climbs out of the folder.
    static func onHost(_ token: String, root: String) -> (path: String, line: Int?)? {
        let (named, line) = split(token)
        var path = named
        if let inRoot = Paths.relative(path, to: root) {
            path = inRoot
        } else if path.hasPrefix("/") || path.hasPrefix("~") {
            return nil
        } else if path.hasPrefix("a/") || path.hasPrefix("b/") {
            path.removeFirst(2)
        }
        var kept: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part != ".." {
                kept.append(part)
            } else if kept.popLast() == nil {
                return nil   // out of the project
            }
        }
        path = kept.joined(separator: "/")
        guard path.contains("/") || path.contains(".") else { return nil }   // a word, not a path
        return (path, line)
    }

    /// Returns a token as a full path on the host, or one from the home there ("~/x"), for a file `onHost` doesn't
    /// take: one outside the project's folder. Nil for a word or a relative path.
    static func elsewhere(_ token: String) -> (path: String, line: Int?)? {
        let (path, line) = split(token)
        return path.hasPrefix("/") || path.hasPrefix("~/") ? (path, line) : nil
    }

    /// The host of a remote project's terminal, from the folder it runs in; nil for a terminal on this Mac.
    static func host(_ cwd: String) -> RemoteHost? { RemoteHost.of(cwd) }

    /// Returns the path on the host of a remote project's file dropped on a terminal, because that is the path a
    /// program there can open.
    static func onHost(_ path: String) -> String { Remotes(home: Paths.root).containing(path)?.remotePath ?? path }
}

/// The popover the terminal shows for a path under the pointer.
@MainActor
final class PathPreview {
    private let app: AppModel
    private let popover = KelpCard()
    /// The preview being read, shown only once its lines (and its changes) are in, so the card opens at its height.
    private var pending: PreviewModel?
    /// Counts the words asked about, so a lookup that ends after the pointer moved on is dropped.
    private var asked = 0
    /// The last word's lookup. The next word stops it, and the drawing of a page with it.
    private var looking: Task<Void, Never>?
    init(app: AppModel) {
        self.app = app
        popover.behavior = .semitransient
        popover.animates = false
    }

    /// Shows the first of `tokens` (the readings of the word under the pointer) that is a file. When none is, it
    /// closes the popover.
    func show(_ tokens: [String], rect: NSRect, in view: NSView, cwd: String, worktree: String?) {
        let projects = app.repos.map(\.path)
        asked += 1
        let ask = asked
        looking?.cancel()
        looking = Task {
            // The lookup stats files in every project: off the main thread, so a slow volume doesn't stall the window.
            let found = await Task.detached {
                tokens.lazy.compactMap { TerminalPaths.resolve($0, cwd: cwd, elsewhere: projects) }.first
            }.value
            guard asked == ask else { return }   // the pointer moved on meanwhile
            guard let found else {
                pending = nil
                popover.close()
                return
            }
            let model = PreviewModel(path: found.path, line: found.line, cwd: cwd, app: app)
            pending = model
            await model.load(worktree: worktree)
            // The pointer moved on meanwhile.
            guard asked == ask, pending === model, view.window != nil else { return }
            popover.contentViewController = Popover.host(PathPreviewView(model: model))
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        }
    }
}

@MainActor
@Observable
final class PreviewModel {
    struct Line: Identifiable {   // mark: + - or space
        let id: Int
        let number: Int?
        let text: String
        let mark: Character
    }
    let path: String, line: Int?, name: String, folder: String
    var lines: [Line] = []
    var image: NSImage?
    var changed = false
    private let app: AppModel

    init(path: String, line: Int?, cwd: String, app: AppModel) {
        self.path = path
        self.line = line
        self.app = app
        name = (path as NSString).lastPathComponent
        // Both paths are standardized, so neither starts with the /private that /tmp and /var resolve to.
        let dir = (path as NSString).deletingLastPathComponent, root = (cwd as NSString).standardizingPath
        folder = Paths.relative(dir, to: root) ?? (dir == root ? "" : (dir as NSString).abbreviatingWithTildeInPath)
    }

    /// Loads the preview. The file is read off the main thread, because a hover over a path on a slow volume mustn't
    /// stall the window. `above` and `most`: the lines shown over the one named, and in all.
    func load(worktree: String?, above: Int = 4, most: Int = 14) async {
        let path = path, line = line
        let isPicture = FilePreviews.pictures.contains((path as NSString).pathExtension.lowercased())
        if isPicture {
            image = await Task.detached { FileManager.default.contents(atPath: path) }.value.flatMap {
                NSImage(data: $0)
            }
            if image != nil { return }   // a damaged one says what it is, as any file does
        }
        let excerpt = await Task.detached { Self.excerpt(path, around: line, above: above, most: most) }.value
        // A document says nothing as text: its first page does, where macOS draws one. A line of text has its number.
        if !isPicture, let kind = FilePreviews.kind(path),
            kind == .always || excerpt.contains(where: { $0.number == nil }),
            let page = await FirstPage.picture(of: path, in: PathPreviewView.imageLargest)
        {
            return image = page
        }
        // When the file has uncommitted changes, show those instead: the hunk that holds the line asked about, or else
        // the first hunk.
        guard let worktree, let hunks = await app.quiet(GitDiff(id: worktree, source: .all, file: path))?.first?.hunks,
            !hunks.isEmpty
        else { return lines = excerpt }
        let hunk =
            hunks.first { hunk in line.map { l in hunk.lines.contains { $0.newLine == l } } ?? false } ?? hunks[0]
        changed = true
        lines = hunk.lines.prefix(16).enumerated().map { index, diffLine in
            Line(
                id: index, number: diffLine.newLine ?? diffLine.oldLine, text: diffLine.text,
                mark: diffLine.kind == .add ? "+" : diffLine.kind == .del ? "-" : " ")
        }
    }

    /// Returns up to `most` lines around the line named (or from the file's start), read from at most its first 256 KB.
    nonisolated static func excerpt(_ path: String, around line: Int?, above: Int, most: Int) -> [Line] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 262_144)) ?? Data()
        guard !data.contains(0) else {
            return [Line(id: 0, number: nil, text: String(localized: "Binary file"), mark: " ")]
        }
        let all = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        let start = max(0, (line ?? 1) - 1 - above)
        return all.indices.dropFirst(start).prefix(most).map {
            Line(id: $0, number: $0 + 1, text: all[$0], mark: " ")
        }
    }
}

struct PathPreviewView: View {
    private static let numberColumn: CGFloat = 34   // a line's number
    static let imageLargest = CGSize(width: 360, height: 240)   // the most a picture's preview takes
    private static let width: CGFloat = 520   // the preview's card
    let model: PreviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack(spacing: Metrics.gap) {
                Text(model.name).font(.ui(TextSize.heading, weight: .semibold))   // a popover's headline
                if !model.folder.isEmpty {
                    Text(model.folder).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if model.changed {
                    Text("Changed").font(.ui(TextSize.caption)).foregroundStyle(Color.textOrange)
                }
            }
            if let img = model.image {
                Image(nsImage: img).resizable().scaledToFit().frame(
                    maxWidth: Self.imageLargest.width, maxHeight: Self.imageLargest.height)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(line.number.map(String.init) ?? "").foregroundStyle(.tertiary).frame(
                                width: Self.numberColumn, alignment: .trailing)
                            Text(line.mark == " " ? line.text : "\(line.mark) \(line.text)").lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(
                                    line.mark == "+" ? Color.textGreen : line.mark == "-" ? Color.textRed : .primary)
                        }
                        .padding(.vertical, 1)
                        .background(
                            line.number == model.line && line.mark == " "
                                ? Color(nsColor: .fillTint(.controlAccentColor)) : .clear)
                    }
                }
                .font(.uiMono(TextSize.caption))
            }
            Text("⌘-click to open · ⌥⌘-click shows it in the Finder").font(.ui(TextSize.caption)).foregroundStyle(
                .tertiary)
        }
        .padding(Metrics.inset).frame(width: Self.width, alignment: .leading)
    }
}
