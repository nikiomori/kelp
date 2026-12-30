import Core
import DesignKit
import KelpKit
import SwiftUI

typealias ChatHelper = SessionConversation.Helper

/// How an agent that the chat's agent started goes.
enum ChatHelperState: Equatable {
    /// `run` is what Kelp knows of it from the hooks, which Claude Code, Codex, OpenCode, Kilo and Qwen Code have, or
    /// from what Grok reports.
    case working(run: Subagent?), done, failed
    /// Its conversation never says how it ended: its agent was stopped or closed first. Or the user said no to it.
    case left(SessionConversation.Step.NotRun? = nil)

    var works: Bool { if case .working = self { true } else { false } }
    var asks: Bool { if case .working(let run?) = self { run.asks == true } else { false } }
    /// What stands for a report where there is none.
    var words: String? {
        switch self {
        case .working, .done: nil
        case .failed: String(localized: "Failed")
        case .left(let why): why?.words ?? String(localized: "Didn’t finish")
        }
    }
}

extension ChatModel {
    /// The hooks of Claude Code, Codex, OpenCode, Kilo and Qwen Code, and Grok's reports, say which agents run. One of
    /// any other's works while its file grows, or while the turn that started it goes on.
    func state(of helper: ChatHelper) -> ChatHelperState {
        let over = over(helper)
        guard let session, session.status != .exited, session.status != .paused else { return over ?? .left() }
        let runs = session.runningSubagents
        // Until its call's result tells its id, only its task does.
        let run =
            runs.first { $0.id == helper.id }
            ?? (helper.ended == nil ? runs.first { SubagentWork($0, of: id, in: app).task == helper.task } : nil)
        if run != nil, !isGivenMore(helper) { return .working(run: run) }
        if let over { return over }
        guard session.agent != Session.claudeAgent else { return .left() }
        let grows = app.latest(SubagentsEvent.self, id)?.steps[helper.id] != nil
        let asked = turns.last { $0.role == .user && $0.amid != true }?.at ?? .distantPast
        return grows || isOn && helper.started >= asked ? .working(run: nil) : .left()
    }

    /// How it ended, as its conversation says. nil while that doesn't.
    private func over(_ helper: ChatHelper) -> ChatHelperState? {
        guard helper.ended != nil else { return nil }
        guard helper.failed == true else { return .done }
        let step = turns.flatMap { $0.steps ?? [] }.first { $0.helpers?.contains(helper) == true }
        return step?.notRun.map { .left($0) } ?? .failed
    }

    /// One that was given more to do once it was done has a row for each time, and only the last is at work.
    private func isGivenMore(_ helper: ChatHelper) -> Bool {
        helper.ended != nil && helpers.last { $0.id == helper.id }.map { $0.started > helper.started } == true
    }
    private var helpers: [ChatHelper] { turns.flatMap { $0.steps ?? [] }.flatMap { $0.helpers ?? [] } }

    /// What an agent at work does now.
    func does(_ helper: ChatHelper, _ state: ChatHelperState) -> String? {
        guard case .working(let run) = state else { return nil }
        let known = run ?? Subagent(id: helper.id, kind: "", task: helper.task, started: helper.started)
        return SubagentWork(known, of: id, in: app).words
    }

    /// The runs with a row where they were started.
    var toldRuns: Set<String> {
        Set(helpers.compactMap { if case .working(let run?) = state(of: $0) { run.id } else { nil } })
    }
    /// The others, without those that nothing is known of. Muse Code tells only that one is at work.
    var untoldRuns: [Subagent] {
        let told = toldRuns
        return (session?.runningSubagents ?? []).filter { run in
            let isKnown = run.task != nil || !run.kind.isEmpty || SubagentWork(run, of: id, in: app).words != nil
            return isKnown && !told.contains(run.id)
        }
    }
}

/// The agents that the chat's agent gave parts of its work, a row for each. The rows stay once they are done.
struct ChatAgents: View {
    let helpers: [ChatHelper], model: ChatModel
    /// Under the line of a finished turn only agents still at work are unfolded.
    var folded = false
    @State private var toggled: Bool?
    @State private var watched: Watched?

    var body: some View {
        let work = helpers.count { model.state(of: $0).works }
        let open = toggled ?? (!folded || work > 0)
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Button {
                model.holds = true
                withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { toggled = !open }
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    Text(verbatim: Self.words(helpers.count, work: work)).lineLimit(1)
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open {
                VStack(alignment: .leading, spacing: Metrics.inset) {
                    ForEach(helpers) { ChatAgentRow(helper: $0, model: model) }
                }
                .foregroundStyle(Color(nsColor: .labelColor))
            }
        }
        .onChange(of: work > 0 || model.working && helpers.contains { $0.ended == nil }, initial: true) { _, live in
            watched = live ? Watched(.subagents, in: model.app) : nil
            watched?.key = model.id
        }
    }

    static func words(_ count: Int, work: Int) -> String {
        let all = String(localized: "\(count) agents")
        return work == 0 ? all : all + ", " + String(localized: "\(work) at work")
    }
}

struct ChatHelperMark: View {
    let state: ChatHelperState
    var body: some View {
        switch state {
        case .working: SpinnerView(mini: true)
        case .done: mark("checkmark", .textGreen).accessibilityLabel("Done")
        case .failed: mark("xmark", .textRed).accessibilityLabel("Failed")
        case .left: mark("minus", .secondary).accessibilityLabel(Text(verbatim: state.words ?? ""))
        }
    }
    private func mark(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.symbol(Metrics.iconSmall)).foregroundStyle(color)
    }
}

/// How long an agent has worked, or how long it took.
struct ChatHelperTime: View {
    let helper: ChatHelper, state: ChatHelperState
    var body: some View {
        if case .working(let run) = state {
            let since = run?.started ?? helper.started
            TimelineView(.periodic(from: since, by: 1)) { ChatTime(seconds: $0.date.timeIntervalSince(since)) }
        } else if let ended = helper.ended {
            ChatTime(seconds: ended.timeIntervalSince(helper.started))
        }
    }
}

/// An agent: its task, what it does now or the first line of its report, and how long it took. A click unfolds what it
/// was told and what it reported.
struct ChatAgentRow: View {
    let helper: ChatHelper, model: ChatModel
    @State private var open = false

    var body: some View {
        let state = model.state(of: helper)
        HStack(alignment: .top, spacing: Metrics.gapWide) {
            VStack(spacing: Metrics.gapWide) {
                ChatHelperMark(state: state).frame(width: Metrics.mark, height: TextSize.of(Metrics.iconSlot))
                if open { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: Metrics.strokeBold) }
            }
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                Button {
                    model.holds = true
                    open.toggle()
                } label: {
                    head(state)
                }
                .buttonStyle(PointerButtonStyle(flush: true))
                .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
                if open { ChatAgentReport(helper: helper, state: state, model: model) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)   // the line at the left is as tall as the words
    }

    private func head(_ state: ChatHelperState) -> some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Group {
                    if helper.task.isEmpty { Text(verbatim: helper.kindName) } else { ChatSaid(helper.task, model) }
                }
                .font(.ui(TextSize.body, weight: .medium)).lineLimit(open ? nil : 1)
                Spacer(minLength: 0)
                ChatHelperTime(helper: helper, state: state)
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            if !open, let line = line(state) {
                Group { if line == report { ChatSaid(line, model) } else { Text(line) } }
                    .font(.ui(TextSize.row)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(state.asks ? Color.textOrange : state == .failed ? .textRed : .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private func line(_ state: ChatHelperState) -> AttributedString? {
        switch state {
        case .working: return model.does(helper, state).map { AttributedString($0) }
        case .left: return state.words.map { AttributedString($0) }
        case .done, .failed: return report ?? state.words.map { AttributedString($0) }
        }
    }
    /// How its report begins. Its Markdown's marks are read, not shown.
    private var report: AttributedString? {
        helper.report.flatMap { ChatMarkdown.blocks($0).first?.texts.first }
    }
}

extension ChatHelper {
    /// "general-purpose" as a name in a line.
    var kindName: String {
        guard let kind, !kind.isEmpty else { return String(localized: "Subagent") }
        return kind.prefix(1).uppercased() + kind.dropFirst()
    }
}

extension SubagentWork {
    /// What it does, or that it asks for permission.
    var words: String? {
        if run.asks == true { return String(localized: "Asks for permission") }
        return step { ChatSteps.words($0.tool, $0.detail) }
    }
}

/// An agent's row unfolded: its facts, what it was told, its report, and the ways to all it did.
private struct ChatAgentReport: View {
    let helper: ChatHelper, state: ChatHelperState, model: ChatModel
    @State private var journal: SessionSubagentJournal.Journal?
    @State private var read = false
    @State private var failed: String?

    /// What a new read waits for: another step, or the end.
    private struct Change: Equatable { var touched: Date?, works: Bool }
    private static let told = 3   // lines of what it was told, before its own words

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if read || journal != nil {
                Text(verbatim: facts).font(.ui(TextSize.row)).foregroundStyle(.secondary).lineLimit(1)
                if let told = journal?.told {
                    ChatSaid(told, model).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                        .lineLimit(Self.told).textSelection(.enabled).help(told)
                }
                if !state.works, let report = journal?.report ?? helper.report {
                    let blocks = ChatMarkdown.blocks(report)
                    AnswerText(
                        turn: "agent " + helper.id, blocks: model.said(blocks),
                        code: Color(nsColor: model.app.themes.codeInk), needle: "", model: model
                    )
                    .onChange(of: blocks, initial: true) { model.sees(blocks) }
                }
                if let failed { Text(verbatim: failed).font(.ui(TextSize.row)).foregroundStyle(Color.textRed) }
                if journal != nil {
                    HStack(spacing: Metrics.gapWide) {
                        Button("All Steps") { SubagentWork.open(helper.id, of: model.id, in: model.app) }
                        Button("Open Beside") {
                            SubagentWork.open(helper.id, of: model.id, in: model.app, split: .right)
                        }
                    }
                    .buttonStyle(BarButtonStyle())
                }
            }
        }
        .task(
            id: Change(
                touched: app.latest(SubagentsEvent.self, model.id)?.steps[helper.id]?.touched, works: state.works)
        ) {
            let (value, error) = await app.tryCall(SessionSubagentJournal(id: model.id, subagent: helper.id))
            guard !Task.isCancelled else { return }
            if let value, let new = value { journal = new }
            (failed, read) = (error, true)
        }
    }
    private var app: AppModel { model.app }

    private var facts: String {
        var parts = [helper.kindName]
        if let journal {
            if let model = journal.model { parts.append(UsageReportView.model(model)) }
            parts.append(String(localized: "\(journal.steps.count) steps"))
            if let context = journal.context { parts.append(String(localized: "\(shortTokens(context)) tokens")) }
        }
        return parts.joined(separator: " · ")
    }
}
