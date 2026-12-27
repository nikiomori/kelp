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
    let lines: [Line]
    @State private var whole = false
    /// The most lines shown before Show All.
    static let few = 20

    nonisolated static func lines(_ hunks: [Hunk]) -> [Line] {
        hunks.enumerated().flatMap { at, hunk in
            hunk.lines.enumerated().map { Line(line: $1, skips: at > 0 && $0 == 0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatDiffLines(lines: whole ? lines : Array(lines.prefix(Self.few)))
            if !whole, lines.count > Self.few {
                Button(String(localized: "Show All")) { whole = true }
                    .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                    .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.lineGap)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }
}

/// Changed lines, each on its colour.
struct ChatDiffLines: View {
    let lines: [ChatDiff.Line]
    /// Its words' sides: under a message they stand at the edge of its words.
    var inset = Metrics.chatGap

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.text).font(.uiMono(TextSize.row)).textSelection(.enabled)
                    .foregroundStyle(line.line.kind == .context ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, inset).padding(.vertical, Metrics.hairline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Self.tint(line.line.kind).map { Color(nsColor: $0) } ?? .clear)
                    .padding(.top, line.skips ? Metrics.gapWide : 0)
            }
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
        _ = app.workbench.openBeside(uri, in: workspace)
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
        guard let mark = marks.first(where: { mark in turn.at.map { mark.at <= $0 } ?? false })   // newest first
        else { return nil }
        return Paths.relative(fullPath(file.path), to: mark.folder).map { (mark, $0) }
    }
}
