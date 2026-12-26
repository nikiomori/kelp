import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The words the agent is saying, laid out as the answer they become, each line fading in as it comes.
struct SayingText: View {
    let text: String, model: ChatModel
    /// It is the last of them, so it may go on.
    var open = true
    var body: some View {
        AnswerText(
            turn: "saying", blocks: model.told(text, open: open), code: Color(nsColor: model.app.themes.codeInk),
            needle: model.found.needle, model: model, fades: true
        )
        .onChange(of: text, initial: true) { model.translateAll() }
    }
}

/// Fades in once, where it stands.
struct FadesIn: ViewModifier {
    let on: Bool
    @State private var shown = false
    func body(content: Content) -> some View {
        content.opacity(!on || shown ? 1 : 0)
            .onAppear { withAnimation(.easeOut(duration: Motion.duration(Motion.appear))) { shown = true } }
    }
}

/// What the agent does now, with the working light over it: for a command how long it has run and what it prints, and
/// a row for each of its subagents at work.
struct ChatLive: View {
    let model: ChatModel
    @State private var watched: Watched?
    /// A command this quick shows only its name, so a run of them doesn't flicker.
    static let slow: TimeInterval = 2

    private var helpers: [Subagent] { model.session?.runningSubagents ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if let running = model.running {
                TimelineView(.periodic(from: running.since, by: 1)) { now in
                    let ran = now.date.timeIntervalSince(running.since)
                    VStack(alignment: .leading, spacing: Metrics.gapWide) {
                        line(since: ran < Self.slow ? nil : ran)
                        if ran >= Self.slow, let lines = running.lines, !lines.isEmpty { ChatPrinting(lines: lines) }
                    }
                }
            } else if let since = helpers.map(\.started).min(), model.session?.stepWords == nil {
                TimelineView(.periodic(from: since, by: 1)) { line(since: $0.date.timeIntervalSince(since)) }
            } else {
                line(since: nil)
            }
            if !helpers.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    ForEach(helpers) { ChatHelperRow(run: $0, model: model) }
                }
                .padding(.leading, Metrics.inset)
            }
        }
        .onChange(of: helpers.isEmpty, initial: true) { _, none in
            watched = none ? nil : Watched(.subagents, in: model.app)
            watched?.key = model.id
        }
    }

    private func line(since ran: TimeInterval?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Text(words).font(.ui(TextSize.reading)).lineLimit(1).truncationMode(.middle).workingLight()
            if let ran { ChatTime(seconds: ran) }
        }
    }

    private var words: String {
        if let step = model.session?.stepWords { return step }
        return helpers.isEmpty ? String(localized: "Working") : String(localized: "\(helpers.count) agents at work")
    }
}

private struct ChatTime: View {
    let seconds: TimeInterval
    var body: some View {
        Text(verbatim: ChatAnswer.took(seconds)).font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
            .fixedSize()
    }
}

/// The last lines a running command printed.
private struct ChatPrinting: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $1).lineLimit(1).truncationMode(.tail) }
        }
        .font(.uiMono(TextSize.caption)).foregroundStyle(.secondary)
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
    }
}

/// A subagent at work: its task, what it does, and for how long. A click opens its journal.
private struct ChatHelperRow: View {
    let run: Subagent, model: ChatModel
    private var work: SubagentWork { SubagentWork(run, of: model.id, in: model.app) }

    var body: some View {
        if let open = work.open {
            Button(action: open) { content }.buttonStyle(PointerButtonStyle(flush: true))
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Text(verbatim: work.task).font(.ui(TextSize.row, weight: .medium))
                .lineLimit(1).layoutPriority(1)
            Text(verbatim: does).font(.ui(TextSize.row)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(run.asks == true ? Color.textOrange : .secondary)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: run.started, by: 1)) {
                ChatTime(seconds: $0.date.timeIntervalSince(run.started))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private var does: String {
        if run.asks == true { return String(localized: "Asks for permission") }
        return work.step { step in
            SessionStep(tool: step.tool, detail: step.detail)?.words
                ?? [ChatSteps.name(step.tool), step.detail].filter { !$0.isEmpty }.joined(separator: " ")
        } ?? ""
    }
}
