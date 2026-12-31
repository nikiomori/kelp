import Core
import DesignKit
import KelpKit
import SwiftUI

enum ChatSteps {
    /// A connector's tool as a permission's card names it: "claude-artifacts: read_artifact".
    static func name(_ tool: String) -> String {
        tool.hasPrefix("mcp__") ? tool.dropFirst(5).replacingOccurrences(of: "__", with: ": ") : tool
    }
    /// What a step does while it runs: "Running swift test", or the tool's name and what it was given.
    static func words(_ tool: String, _ detail: String) -> String {
        SessionStep(tool: tool, detail: detail)?.words
            ?? [name(tool), detail].filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// A step in a list of them: the file or the command, which say what was done, and before anything else its tool.
    static func row(_ tool: String, _ detail: String) -> String {
        let plain = ["read", "edit", "write", "multiedit", "bash", "shell", "shell_command", "exec_command"]
        return plain.contains(tool.lowercased()) && !detail.isEmpty
            ? detail : [name(tool), detail].filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// A file by its path in the project.
    static func detail(_ detail: String, in folder: String?) -> String {
        guard detail.hasPrefix("/"), let folder else { return detail }
        return Paths.relative(detail, to: folder) ?? detail
    }
}

extension SessionConversation.Step.NotRun {
    var words: String {
        switch self {
        case .denied: String(localized: "Denied")
        case .skipped: String(localized: "Skipped")
        }
    }
}

/// One step of a run of tools, on a line. A click opens its command whole, and what it printed or the lines it changed
/// under it.
struct ChatStepRow: View {
    let step: SessionConversation.Step, model: ChatModel
    @State private var open = false
    @State private var all = false
    @State private var result: SessionStepResult.Output?
    @State private var read = false

    var body: some View {
        let detail = ChatSteps.detail(open ? result?.command ?? step.detail : step.detail, in: model.session?.cwd)
        let lines = ChatSteps.row(step.tool, detail).components(separatedBy: "\n")
        let shown = all ? lines : Array(lines.prefix(ChatStepLines.shown))
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            Button {
                model.holds = true
                open.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Text(verbatim: shown.joined(separator: "\n"))
                        .lineLimit(open ? nil : 1).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    if let left = step.notRun {
                        Text(verbatim: left.words).fixedSize()
                    } else if step.failed == true {
                        Text("Failed").foregroundStyle(Color.textRed).fixedSize()
                    }
                }
                .font(.chat(TextSize.row)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true)).disabled(step.id == nil)
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open, shown.count < lines.count {
                ShowAll {
                    model.holds = true
                    all = true
                }
            }
            if open { opened }
        }
        .task(id: open) {
            guard open, !read, let id = step.id else { return }
            result = await app.quiet(SessionStepResult(id: model.id, step: id)) ?? nil
            // It grows once more, after its command.
            if !Task.isCancelled { (read, model.holds) = (true, true) }
        }
    }
    private var app: AppModel { model.app }

    @ViewBuilder private var opened: some View {
        if let lines = result?.lines, !lines.isEmpty {
            ChatStepLines(lines: lines, changed: true, model: model)
        } else if let text = result?.text, !text.isEmpty {
            ChatStepLines(lines: text.components(separatedBy: "\n"), changed: false, model: model)
        } else if read {
            Text(result?.text == nil ? "The result isn’t in the conversation yet." : "It printed nothing.")
                .font(.chat(TextSize.row)).foregroundStyle(.secondary)
        }
    }
}

private struct ShowAll: View {
    let show: () -> Void
    var body: some View {
        Button(String(localized: "Show All"), action: show)
            .buttonStyle(PointerButtonStyle(flush: true)).font(.chat(TextSize.row)).foregroundStyle(.secondary)
    }
}

/// Lines a step printed or changed. A long output shows its first lines until Show All.
struct ChatStepLines: View {
    let lines: [String], changed: Bool, model: ChatModel
    @State private var all = false
    static let shown = 12

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Text(text).font(.chatMono(TextSize.caption)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !all, lines.count > Self.shown {
                ShowAll {
                    model.holds = true
                    all = true
                }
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
