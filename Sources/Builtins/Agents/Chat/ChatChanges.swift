import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// How many lines were added and removed.
struct ChatCounts: View {
    let added: Int, removed: Int
    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(Color.textGreen) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(Color.textRed) }
        }
        .fixedSize()
    }
}

/// How many files a piece of work changed and how much, or that they were put back since (Undo Turn).
struct ChatFilesCount: View {
    let files: [SessionTurn.Turn.File], isBack: Bool
    var body: some View {
        let added = files.reduce(0) { $0 + $1.added }, removed = files.reduce(0) { $0 + $1.removed }
        if isBack {
            Text("\(files.count) files put back")
            HStack(spacing: Metrics.gapWide) {
                if added > 0 { Text(verbatim: "+\(added)") }
                if removed > 0 { Text(verbatim: "−\(removed)") }
            }
        } else {
            Text("\(files.count) files")
            ChatCounts(added: added, removed: removed)
        }
    }
}

/// The changed lines of a file, with those around them.
struct ChatDiff: View {
    struct Line: Equatable {
        var line: DiffLine
        /// Lines were left out before it.
        var skips = false
        var text: String {
            switch line.kind {
            case .context: "  " + line.text
            case .add: "+ " + line.text
            case .del: "- " + line.text
            }
        }
    }
    let lines: [Line], path: String
    @State private var whole = false
    @AppStorage(CodeWrap.key) private var wraps = false
    /// The most lines shown before Show All.
    static let few = 20

    nonisolated static func lines(_ hunks: [Hunk]) -> [Line] {
        hunks.enumerated().flatMap { at, hunk in
            hunk.lines.enumerated().map { Line(line: $1, skips: at > 0 && $0 == 0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatDiffLines(lines: whole ? lines : Array(lines.prefix(Self.few)), path: path, wraps: wraps)
            if !whole, lines.count > Self.few {
                Button(String(localized: "Show All")) { whole = true }
                    .buttonStyle(PointerButtonStyle(flush: true)).font(.chat(TextSize.row)).foregroundStyle(.secondary)
                    .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.lineGap)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
        .blockTools(wraps: $wraps, copy: String(localized: "Copy Code")) {
            lines.map { ($0.line.kind == .add ? "+" : $0.line.kind == .del ? "-" : " ") + $0.line.text }
                .joined(separator: "\n")
        }
    }
}

/// Changed lines, each on its colour, in the editor's colours for the file at `path`.
struct ChatDiffLines: View {
    let lines: [ChatDiff.Line], path: String?
    /// Its words' sides: under a message they stand at the edge of its words.
    var inset = Metrics.chatGap
    /// Long lines go on under themselves. Else they all scroll sideways together.
    var wraps = true, needle = ""
    @State private var inked = InkedLines()
    /// Limit: more lines than this always wrap, as only then are those out of sight not drawn.
    static let most = 400
    /// How far a line's colour goes on behind the edge, for the lines longer than it.
    private static let far: CGFloat = 10_000

    var body: some View {
        if wraps || lines.count > Self.most {
            LazyVStack(alignment: .leading, spacing: 0) { rows(true) }
        } else {
            ChatSideways { VStack(alignment: .leading, spacing: 0) { rows(false) } }
        }
    }

    private func rows(_ wraps: Bool) -> some View {
        let words = inked.words(lines, path)
        return ForEach(Array(zip(lines, words).enumerated()), id: \.offset) { _, row in
            let (line, words) = row
            Text(ChatWords.marked(words, needle)).font(.chatMono(TextSize.row)).textSelection(.enabled)
                .foregroundStyle(line.line.kind == .context ? .secondary : .primary)
                .fixedSize(horizontal: !wraps, vertical: true)
                .padding(.horizontal, inset).padding(.vertical, Metrics.hairline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    (Self.tint(line.line.kind).map { Color(nsColor: $0) } ?? .clear)
                        .padding(.trailing, wraps ? 0 : -Self.far)
                }
                .padding(.top, line.skips ? Metrics.gapWide : 0)
        }
    }

    private static func tint(_ kind: DiffLine.Kind) -> NSColor? {
        switch kind {
        case .context: nil
        case .add: .diffAdded
        case .del: .diffRemoved
        }
    }
}

extension ChatModel {
    /// Opens a changed file beside the chat: its diff in the turn it was changed in, or the file itself when Kelp has
    /// no snapshot of that turn (a project on a host, a turn long past).
    func open(_ file: SessionTurn.Turn.File, of turn: Turn) async {
        guard let workspace = session?.worktreeId else { return }
        let uri =
            await kept(file, of: turn).map {
                TabURI.diff(workspace, file: $0.path, source: .turn, session: id, turn: $0.mark.id)
            } ?? TabURI.file(fullPath(file.path))
        _ = app.workbench.openBeside(uri, in: workspace, of: id)
    }

    /// What a turn changed in `file`, or nil when there are no lines to show.
    func changes(in file: SessionTurn.Turn.File, of turn: Turn) async -> [Hunk]? {
        guard let workspace = session?.worktreeId, let (mark, path) = await kept(file, of: turn) else { return nil }
        var ask = GitDiff(id: workspace, source: .turn, file: path, session: id)
        ask.turn = mark.id
        let hunks = await app.quiet(ask)?.first?.hunks ?? []
        return hunks.isEmpty ? nil : hunks
    }

    /// The copy of the files from before `turn`, and where `file` is in it.
    private func kept(_ file: SessionTurn.Turn.File, of turn: Turn) async -> (mark: SessionTurns.Mark, path: String)? {
        let marks = await app.quiet(SessionTurns(id: id)) ?? []
        let sent = turns.filter { $0.role == .user && $0.amid != true }.compactMap(\.at)
        guard let at = turn.at, let mark = Self.mark(marks, before: at, sent: sent) else { return nil }
        return Paths.relative(fullPath(file.path), to: mark.folder).map { (mark, $0) }
    }

    /// The newest copy by `at`, or the one that was made as the last message before it came: that one is dated when it
    /// was finished, which can be after the turn's first step. `marks` are the newest first, `sent` the oldest.
    nonisolated static func mark(_ marks: [SessionTurns.Mark], before at: Date, sent: [Date]) -> SessionTurns.Mark? {
        let next = sent.first { $0 > at } ?? .distantFuture
        let own = sent.last { $0 <= at }.flatMap { ChatEdit.mark(marks.filter { $0.at < next }, at: $0) }
        return [own, marks.first { $0.at <= at }].compactMap(\.self).max { $0.at < $1.at }
    }
}
