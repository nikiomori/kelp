import Core
import DesignKit
import KelpKit
import SwiftUI

/// One turn of a chat: a prompt on its band, a run of tools as one line, or the agent's words.
struct TurnView: View, Equatable {
    let turn: ChatModel.Turn, model: ChatModel, code: NSColor
    /// What opens the page the agent works on now, when this is the turn it does so in.
    var page: String?

    nonisolated static func == (left: TurnView, right: TurnView) -> Bool {
        left.turn == right.turn && left.code == right.code && left.page == right.page
    }

    var body: some View {
        switch turn.role {
        case .user: PromptBand(text: turn.text)
        case .did: RunOfTools(turn: turn, model: model, page: page)
        case .agent:
            AnswerText(blocks: ChatMarkdown.blocks(turn.text), code: Color(nsColor: code))
                .contextMenu { Button(String(localized: "Copy Answer")) { copyText(turn.text) } }
        }
    }
}

struct PromptBand: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.ui(TextSize.body, weight: .medium)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
    }
}

/// What the agent did between its words: one grey line that unfolds into every step, then the files it changed.
private struct RunOfTools: View {
    let turn: ChatModel.Turn, model: ChatModel, page: String?
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { open.toggle() }
            } label: {
                HStack(spacing: Metrics.gap) {
                    Text(verbatim: turn.text).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open { steps }
            let pictures = ChatPicture.all(turn.steps)
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            if let pages = turn.pages, !pages.isEmpty {
                VStack(spacing: 0) {
                    ForEach(pages, id: \.item.target) {
                        ChatPageRow(page: $0, now: $0.item.target == page, model: model)
                    }
                }
            }
            if let files = turn.files, !files.isEmpty {
                VStack(spacing: 0) { ForEach(files, id: \.path) { FileRow(file: $0, turn: turn, model: model) } }
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            ForEach(Array((turn.steps ?? []).enumerated()), id: \.offset) { _, step in
                ChatStepRow(step: step, model: model)
            }
        }
        .padding(.leading, Metrics.inset)
    }
}

private struct FileRow: View {
    let file: SessionTurn.Turn.File, turn: ChatModel.Turn, model: ChatModel

    var body: some View {
        Button {
            Task { await model.open(file, of: turn) }
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Text(verbatim: (file.path as NSString).lastPathComponent).font(.ui(TextSize.row, weight: .medium))
                    .lineLimit(1).layoutPriority(1)
                Text(verbatim: model.folder(of: file.path)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                if file.added > 0 { Text(verbatim: "+\(file.added)").foregroundStyle(Color.textGreen) }
                if file.removed > 0 { Text(verbatim: "−\(file.removed)").foregroundStyle(Color.textRed) }
            }
            .font(.ui(TextSize.row).monospacedDigit())
            .frame(minHeight: TextSize.of(Metrics.row))
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .help(file.path)
    }
}

/// The agent's words, block by block.
/// Limit: text is selected one block at a time; Copy Answer takes all of it.
struct AnswerText: View {
    let blocks: [ChatMarkdown.Block], code: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(block) }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(_ block: ChatMarkdown.Block) -> some View {
        switch block {
        case .text(let text, let heading):
            words(text, heading.map { $0 < 3 ? TextSize.heading : TextSize.body }, bold: heading != nil)
        case .item(let text, let mark, let depth):
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
                Text(verbatim: mark ?? "").font(.ui(TextSize.body).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(minWidth: Metrics.appIcon, alignment: .trailing)
                words(text)
            }
            .padding(.leading, CGFloat(depth - 1) * Metrics.pageInset)
        case .quote(let text):
            words(text).foregroundStyle(.secondary).padding(.leading, Metrics.inset)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: Metrics.strokeBold)
                }
        case .code(let text): codeBlock(text)
        case .rule: Divider()
        case .table(let rows): table(rows)
        }
    }

    private func words(_ text: AttributedString, _ size: CGFloat? = nil, bold: Bool = false) -> some View {
        var text = text
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].foregroundColor = code
            text[run.range].font = .uiMono(TextSize.row)
        }
        return Text(text).font(.ui(size ?? TextSize.body, weight: bold ? .semibold : .regular))
            .lineSpacing(Metrics.lineGap).fixedSize(horizontal: false, vertical: true)
    }

    private func codeBlock(_ text: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: text).font(.uiMono(TextSize.row)).fixedSize().padding(Metrics.inset)
        }
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        )
        .contextMenu { Button(String(localized: "Copy Code")) { copyText(text) } }
    }

    private func table(_ rows: [[AttributedString]]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: Metrics.pageInset, verticalSpacing: Metrics.gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in words(cell, bold: index == 0) }
                }
                if index == 0 { Divider() }
            }
        }
    }
}
