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
            needle: model.found.needle, model: model, fadesOver: model.app.themes.terminalBackground,
            isWritten: open
        )
        .onAppear { model.stepOver = model.session?.stepWords }
        .onChange(of: text, initial: true) { model.translateAll() }
    }
}

/// Fades in once, where it stands: out of a cover in the colour under it. Core Animation does it, as it moves the
/// working light: for each frame of a fade of SwiftUI's own, the whole chat was laid out again. A mask would do it too,
/// but draws what it is on aside, where the system's greys, which are added to what is under them, come out darker.
struct FadesIn: ViewModifier {
    /// The colour it stands on; without one it is there at once.
    let over: NSColor?
    func body(content: Content) -> some View {
        content.overlay {
            if let over, !Motion.reduced {
                FadingCover(ground: over).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct FadingCover: NSViewRepresentable {
    let ground: NSColor
    func makeNSView(context: Context) -> FillStack {
        let view = FillStack()
        view.wantsLayer = true
        view.alphaValue = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = Motion.appear
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(fade, forKey: "opacity")
        return view
    }
    func updateNSView(_ view: FillStack, context: Context) { view.fill = ground }
}

/// What the agent does now and for how long, with the working light over it: for a command what it prints as well, and
/// a row for each of its subagents at work that has none where it was started. While its request to the model fails it
/// says why, and when it is sent again.
struct ChatLive: View {
    let model: ChatModel
    @State private var watched: Watched?
    /// A step this quick shows only its name, so a run of them doesn't flicker.
    static let slow: TimeInterval = 2
    /// The line's. With it, what comes in its place takes as much room: the line under an answer (`ChatActs`), which is
    /// nearer to the words.
    static let height = Metrics.control + Metrics.gapWide - Metrics.chatGap

    private var helpers: [Subagent] { model.session?.runningSubagents ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            let running = model.running
            if let failing = model.failing {
                ChatNoteLine(note: failing.note, model: model)
                TimelineView(.periodic(from: .now, by: 1)) { now in
                    line(failing.next(at: now.date, ChatAnswer.took), since: nil)
                }
            } else if let thinking = model.thinksNow {
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    TimelineView(.periodic(from: thinking.since, by: 1)) {
                        line(String(localized: "Thinking"), since: $0.date.timeIntervalSince(thinking.since))
                    }
                    ChatThinking(text: thinking.text, model: model).id(thinking.since)
                }
                .onAppear { model.stepOver = model.session?.stepWords }   // the step before it is over
            } else if let since = running?.since ?? model.stepNow?.since {
                TimelineView(.periodic(from: since, by: 1)) { now in
                    let ran = now.date.timeIntervalSince(since)
                    VStack(alignment: .leading, spacing: Metrics.gapWide) {
                        line(words, since: ran < Self.slow ? nil : ran)
                        if ran >= Self.slow, let lines = running?.lines, !lines.isEmpty { ChatPrinting(lines: lines) }
                    }
                }
            } else if let since = helpers.map(\.started).min(), model.doing == nil {
                TimelineView(.periodic(from: since, by: 1)) { line(words, since: $0.date.timeIntervalSince(since)) }
            } else {
                line(words, since: nil, quiet: model.quietSince)
            }
            let untold = model.untoldRuns
            if !untold.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    ForEach(untold) { ChatHelperRow(run: $0, model: model) }
                }
                .padding(.leading, Metrics.inset)
            }
        }
        .onChange(of: helpers.isEmpty, initial: true) { _, none in
            watched = none ? nil : Watched(.subagents, in: model.app)
            watched?.key = model.id
        }
    }

    private func line(_ words: String, since ran: TimeInterval?, quiet: Date? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Text(words).font(.chat(TextSize.reading)).lineLimit(1).truncationMode(.middle).workingLight()
            if let ran { ChatTime(seconds: ran) }
            if let quiet {
                TimelineView(.periodic(from: quiet, by: 60)) {
                    Text("No news for \(ChatAnswer.minutes($0.date.timeIntervalSince(quiet)))")
                        .font(.chat(TextSize.row).monospacedDigit()).foregroundStyle(Color.textOrange).fixedSize()
                }
            }
        }
        .frame(height: Self.height)
    }

    var words: String {
        if let step = model.doing { return step }
        guard helpers.isEmpty else { return String(localized: "\(helpers.count) agents at work") }
        // As its row says it, but until the turn's end is on the page.
        return model.working ? model.session?.statusWords ?? "" : AgentStatus.working.words
    }
}

extension ChatModel {
    /// The step the agent is at, in words. Once it writes the last one is over, though nothing says so before the next.
    var doing: String? {
        let step = session?.stepWords
        guard running != nil || saying.isEmpty && (step == nil || step != stepOver) else { return nil }
        return step ?? stepNow.map { ChatSteps.words($0.tool, $0.detail) }
    }
    /// Since when nothing came from the agent, once that is minutes. What it writes now is news no hook tells of.
    var quietSince: Date? { working && saying.isEmpty ? session?.quietSince : nil }
    /// When the turn began, later by as long as the agent waited for answers in it.
    var workedSince: Date? {
        guard working, let session else { return nil }
        return session.turnAt?.addingTimeInterval(session.waited ?? 0)
    }
    /// The agent's request to the model fails, and it sends it again by itself.
    var failing: ConversationEvent.Failing? { working ? app.latest(ConversationEvent.self, id)?.failing : nil }
}

extension ConversationEvent.Failing {
    /// What failed, as the conversation says it once the agent gives up.
    var note: ChatNotice {
        var note = ChatNotice(.requestFailed, why)
        note.times = times
        return note
    }
}

struct ChatTime: View {
    let seconds: TimeInterval
    var body: some View {
        Text(verbatim: ChatAnswer.took(seconds)).font(.chat(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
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
        .font(.chatMono(TextSize.caption)).foregroundStyle(.secondary)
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
            Text(verbatim: work.task).font(.chat(TextSize.row, weight: .medium))
                .lineLimit(1).layoutPriority(1)
            Text(verbatim: work.words ?? "").font(.chat(TextSize.row)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(run.asks == true ? Color.textOrange : .secondary)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: run.started, by: 1)) {
                ChatTime(seconds: $0.date.timeIntervalSince(run.started))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}
