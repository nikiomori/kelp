import Core
import DesignKit
import KelpKit
import SwiftUI

/// One step of a run of tools. A click opens what it printed, or the lines it changed, under it.
struct ChatStepRow: View {
    let step: SessionConversation.Step, model: ChatModel
    @State private var open = false
    @State private var result: SessionStepResult.Output?
    @State private var read = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            Button {
                open.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).opacity(step.id == nil ? 0 : 1)
                    Text(verbatim: step.tool).font(.ui(TextSize.row)).fixedSize()
                    Text(verbatim: step.detail).font(.uiMono(TextSize.caption)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    if step.failed == true {
                        Text("Failed").font(.ui(TextSize.caption)).foregroundStyle(Color.textRed).fixedSize()
                    }
                }
            }
            .buttonStyle(PointerButtonStyle(flush: true)).disabled(step.id == nil)
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open { opened.padding(.leading, Metrics.pageInset) }
        }
        .task(id: open) {
            guard open, !read, let id = step.id else { return }
            result = await app.quiet(SessionStepResult(id: model.id, step: id)) ?? nil
            read = !Task.isCancelled
        }
    }
    private var app: AppModel { model.app }

    @ViewBuilder private var opened: some View {
        if let lines = result?.lines, !lines.isEmpty {
            ChatStepLines(lines: lines, changed: true)
        } else if let text = result?.text, !text.isEmpty {
            ChatStepLines(lines: text.components(separatedBy: "\n"), changed: false)
        } else if read {
            Text(result == nil ? "The result isn’t in the conversation yet." : "It printed nothing.")
                .font(.ui(TextSize.row)).foregroundStyle(.secondary)
        }
    }
}

/// Lines a step printed or changed. A long output shows its first lines until Show All.
struct ChatStepLines: View {
    let lines: [String], changed: Bool
    @State private var all = false
    static let shown = 12

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Text(text).font(.uiMono(TextSize.caption)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !all, lines.count > Self.shown {
                Button(String(localized: "Show All")) { all = true }
                    .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
    }

    private var text: AttributedString {
        var text = AttributedString()
        for (index, line) in (all ? lines[...] : lines.prefix(Self.shown)).enumerated() {
            var piece = AttributedString((index > 0 ? "\n" : "") + line)
            if changed, line.hasPrefix("+") { piece.foregroundColor = .textGreen }
            if changed, line.hasPrefix("-") { piece.foregroundColor = .textRed }
            text += piece
        }
        return text
    }
}
