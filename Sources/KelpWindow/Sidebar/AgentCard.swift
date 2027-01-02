// An agent's hover card: what it says, then the rest in grey, with its state in a footer line.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI
import WorkbenchKit

/// The card of one agent's row or tab. One thing is at size: what the agent says (its question, while it needs you).
/// The chat's name is a caption above it, since the row under the pointer names it already. Everything else is grey,
/// and the state word is the card's one colour, as on the row. Under a hairline, the footer has the state and how long,
/// the files the last turn changed and how full the context is; a click on that opens what filled it, remembered.
struct AgentCard: View {
    let model: CardModel, agent: Session
    @AppStorage("sidebar.card.contextOpen") private var contextOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            caption
            if !agent.summary.isEmpty {
                // A question is read here without switching to the agent, so it gets room to the end.
                Text(CardView.says(agent, model.app)).font(.ui(TextSize.heading))
                    .lineLimit(agent.status == .waiting ? 12 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AgentFacts(model: model, agent: agent)
            if let plan = agent.shownPlan {
                Divider()
                PlanList(plan: plan)
            }
            if let branch = model.branch { OwnBranch(model: model, branch: branch) }
            if let folder = model.folder, let pr = model.app.extensions.all.ci?.card(folder) { pr }
            if let changes = model.changes { NotCommitted(changes: changes) }
            CardPages(model: model)
            MuteLine(model: model)
            Divider()
            footer
            if let usage = model.context {
                ContextBlock(model: model, window: usage.window, open: contextOpen || model.compact != nil)
            }
        }
    }

    private var caption: some View {
        HStack(spacing: Metrics.gapWide) {
            Text(model.title).font(.ui(TextSize.row, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if !model.subtitle.isEmpty { Text(model.subtitle).font(.ui(TextSize.row)).lineLimit(1).layoutPriority(-1) }
        }
        .foregroundStyle(.secondary)
    }

    /// "Working · 9m · no news for 7m" on the left; the last turn's files and the context's pie on the right.
    private var footer: some View {
        HStack(spacing: Metrics.gapWide) {
            StateWords(agent: agent, app: model.app) { words in
                (Text(words).fontWeight(.semibold).foregroundColor(
                    agent.answeredAtWork ? Color(nsColor: SidebarInk.answered) : Self.stateColor(agent.markStatus))
                    + Text(" · \(shortAgo(agent.since))")
                    + Text(Self.quiet(agent).map { " · \($0)" } ?? ""))
                    .lineLimit(1)
            }
            Spacer(minLength: Metrics.gapWide)
            if let files = model.turnFiles {
                HStack(spacing: Metrics.lineGap * 2) {
                    Image(systemName: "doc").font(.symbol(Metrics.iconTiny))
                    Text("\(files)")
                }
                .help(model.turn ?? "")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.turn ?? "")
            }
            if let usage = model.context { contextToggle(usage) }
        }
        .font(.ui(TextSize.row).monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private func contextToggle(_ usage: SessionContextWindow.Usage) -> some View {
        let share = Int(min(1, Double(usage.used) / Double(max(1, usage.window))) * 100)
        let words = String(localized: "Context \(share)% · \(usage.used / 1000)k of \(usage.window / 1000)k tokens")
        return Button {
            withAnimation(.fold) { contextOpen.toggle() }   // the parts come and go as a fold does
        } label: {
            HStack(spacing: Metrics.lineGap * 2) {
                ContextPie(usage: usage).frame(width: Metrics.mark, height: Metrics.mark)
                Text("\(share)%").foregroundStyle(Color(nsColor: ContextMeter.textColor(ContextMeter.level(usage))))
            }
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .help(words)
        .accessibilityLabel(words)
    }

    /// The state word's colour, as the row's: orange when it needs you, red when it failed, ink otherwise.
    static func stateColor(_ status: AgentStatus) -> Color {
        switch status {
        case .waiting: Color(nsColor: .textOrange)
        case .error: Color(nsColor: .textRed)
        default: .primary
        }
    }

    /// "no news for 7m", while a working agent has said nothing for a while.
    static func quiet(_ agent: Session) -> String? {
        guard let since = agent.quietSince, agent.status == .working else { return nil }
        return String(localized: "no news for \(shortSpan(Date().timeIntervalSince(since)))")
    }
}

/// Draws a chat's state in words. A card is of the moment it opened, but these follow a request to the model that
/// fails, and count down to the next try.
struct StateWords<Content: View>: View {
    let agent: Session, app: AppModel
    @ViewBuilder let content: (String) -> Content
    var body: some View {
        if let failing = app.session(agent.id)?.failing {
            TimelineView(.periodic(from: .now, by: 1)) { content(failing.next(at: $0.date)) }
        } else {
            content(calm.statusWords)
        }
    }
    private var calm: Session {
        var agent = agent
        agent.failing = nil
        return agent
    }
}

/// The grey lines under what the agent says: its goal, its task, how its state was read, where it works, and what
/// extensions add (the browser's pages), then its subagents and the quick replies.
private struct AgentFacts: View {
    let model: CardModel, agent: Session
    var body: some View {
        // The task the chat was started for, the person's line, as its project's tasks were last read.
        let task = TasksEvent.task(of: agent, in: model.app)
        let guessed = agent.guessed == true && [.working, .done].contains(agent.status)
        let known: [Any?] = [
            agent.failing, agent.goal, task, guessed ? true : nil, agent.reporterLine, agent.workingElsewhere,
            model.coldCache
        ]
        if known.contains(where: { $0 != nil }) {   // an empty block would still take its room
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                if let failing = agent.failing { Text(failing.words).lineLimit(3) }
                if let goal = agent.goal { Text("Goal: \(goal)").lineLimit(3) }
                if let task {
                    Label(task.title, systemImage: task.state == .done ? "checkmark.square" : "square").lineLimit(2)
                }
                if guessed {
                    Text("Read off the screen: a guess, so Kelp won’t call it done or notify")
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let reporter = agent.reporterLine { Text(reporter).lineLimit(1) }
                if let elsewhere = agent.workingElsewhere { Text(elsewhere).lineLimit(1).truncationMode(.middle) }
                if let cold = model.coldCache { Text(cold).fixedSize(horizontal: false, vertical: true) }
            }
            .font(.ui(TextSize.row)).foregroundStyle(.secondary)
        }
        let close: @MainActor () -> Void = { [model] in model.closeCard() }
        let parts = model.app.extensions.all.agentCards.compactMap { $0(agent, close) }
        ForEach(parts.indices, id: \.self) { parts[$0] }
        AgentWork(model: model, id: agent.id)
        if QuickReply.fits(agent) {
            HStack(spacing: Metrics.gap) {
                ForEach(QuickReply.all) { reply in
                    Button(reply.title) { model.reply(reply.text, to: agent.id) }.controlSize(.small)
                }
            }
        }
    }
}
