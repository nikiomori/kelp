import Core
import DesignKit
import KelpKit
import SwiftUI

extension ChatModel {
    /// The agent's goal and plan, each as the conversation's file has it, else as its hooks tell.
    var aims: ChatAims? {
        guard let session, session.status != .exited else { return nil }
        let read = conversation?.aims, steps = session.shownPlan.flatMap { $0.finished ? nil : $0.items }
        let plan = read.flatMap { $0.plan.isEmpty ? nil : $0.plan } ?? steps.map { [ChatAims.Phase(items: $0)] } ?? []
        let goal = read?.goal ?? session.goal.map { ChatAims.Goal($0) }
        return plan.isEmpty && goal == nil ? nil : ChatAims(plan: plan, goal: goal)
    }

    /// The agents started together with one that is still at work, and the turn each has its row in.
    var team: [(helper: ChatHelper, turn: String)] {
        turns.flatMap { turn -> [(helper: ChatHelper, turn: String)] in
            let helpers = (turn.steps ?? []).flatMap { $0.helpers ?? [] }
            return helpers.contains { state(of: $0).works } ? helpers.map { ($0, turn.id) } : []
        }
    }
}

/// Over the field: how far the agent is through its plan and the step it is on, how many agents work for it, how long
/// it has been after its goal, and what it left running. It shows only what there is. A click unfolds all of it,
/// upwards.
struct ChatNow: View {
    let model: ChatModel
    @State private var open = false

    var body: some View {
        let aims = model.aims, team = model.team
        if aims != nil || !team.isEmpty || !model.leftRunning.isEmpty {
            let shape = RoundedRectangle(cornerRadius: Metrics.radiusXL, style: .continuous)
            VStack(spacing: 0) {
                if open {
                    let all = ChatNowParts(aims: aims, team: team, model: model)
                    ViewThatFits(in: .vertical) {   // one too tall for the pane scrolls
                        all
                        ScrollView { all }
                    }
                    Divider()
                }
                if aims == nil, team.isEmpty, model.leftRunning.count == 1 {
                    ChatCommandLine(command: model.leftRunning[0], model: model, isOpen: open) {
                        open.toggle()
                    } end: {
                        chevron.foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Metrics.inset).frame(height: ChatText.of(Metrics.rowMenu))
                } else {
                    Button {
                        open.toggle()   // at once: the conversation scrolls to its end by the size this has
                    } label: {
                        line(aims, work: team.count { model.state(of: $0.helper).works })
                    }
                    .buttonStyle(PointerButtonStyle(flush: true))
                    .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
                }
            }
            .font(.chat(TextSize.row))
            .background(Color(nsColor: .fillRest), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.sheetEdge))
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.up").font(.symbol(Metrics.iconTiny)).rotationEffect(.degrees(open ? 180 : 0))
    }

    private func line(_ aims: ChatAims?, work: Int) -> some View {
        let plan = aims?.steps, goal = aims?.goal, running = model.leftRunning.count
        return HStack(spacing: Metrics.gapWide) {
            if let plan, !plan.items.isEmpty {
                ChatPie(part: Double(plan.done) / Double(plan.items.count))
                Text("\(plan.done) of \(plan.items.count)").fontWeight(.semibold).monospacedDigit().fixedSize()
                ChatSaid(plan.now?.text ?? "", model).foregroundStyle(.secondary).lineLimit(1)
            } else if let goal {
                Image(systemName: "target").font(.symbol(Metrics.iconSmall))
                Text(verbatim: goal.text).lineLimit(1)
            } else if work > 0 || running == 0 {
                Image(systemName: "person.2").font(.symbol(Metrics.iconSmall))
                Text("\(work) agents at work").lineLimit(1)
            } else {
                Image(systemName: "terminal").font(.symbol(Metrics.iconSmall))
                Text("\(running) commands running").fontWeight(.medium).lineLimit(1)
            }
            Spacer(minLength: 0)
            Group {
                if work > 0, aims != nil {
                    HStack(spacing: Metrics.gapTight) {
                        Image(systemName: "person.2").font(.symbol(Metrics.iconSmall))
                        Text(verbatim: "\(work)").monospacedDigit()
                    }
                    .accessibilityElement().accessibilityLabel(Text("\(work) agents at work"))
                }
                if running > 0, aims != nil || work > 0 {
                    HStack(spacing: Metrics.gapTight) {
                        Image(systemName: "terminal").font(.symbol(Metrics.iconSmall))
                        Text(verbatim: "\(running)").monospacedDigit()
                    }
                    .accessibilityElement().accessibilityLabel(Text("\(running) commands running"))
                }
                if let goal, goal.since != nil || goal.paused != nil {
                    HStack(spacing: Metrics.gapTight) {
                        if plan?.items.isEmpty == false {
                            Image(systemName: "target").font(.symbol(Metrics.iconSmall)).accessibilityLabel("Goal")
                        }
                        ChatGoalTime(goal: goal, runs: model.goalRuns)
                    }
                }
                chevron
            }
            .foregroundStyle(.secondary).fixedSize()
        }
        .padding(.horizontal, Metrics.inset).frame(height: ChatText.of(Metrics.rowMenu))
        .contentShape(Rectangle())
    }
}

extension ChatModel {
    /// The time after a goal goes on while the agent is at it.
    var goalRuns: Bool { working || session?.status == .waiting }
}

/// How long the agent has been after its goal: "42 min". Nothing when that isn't known now.
struct ChatGoalTime: View {
    let goal: ChatAims.Goal, runs: Bool
    var body: some View {
        if let paused = goal.paused {
            Text("Paused at \(Self.words(paused))")
        } else if runs, let since = goal.since {
            TimelineView(.periodic(from: since, by: 1)) {
                Text(verbatim: Self.words($0.date.timeIntervalSince(since))).monospacedDigit()
            }
        }
    }
    /// In minutes, since a goal takes hours: under one it says the seconds.
    static func words(_ seconds: Double) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(max(1, seconds.rounded(.down)))
            .formatted(.units(allowed: units, width: .abbreviated, fractionalPart: .hide(rounded: .down)))
    }
}

/// How far, as a filled part of a circle.
private struct ChatPie: View {
    let part: Double
    var body: some View {
        ZStack {
            Circle().strokeBorder(lineWidth: Metrics.hairline)
            Path { path in
                let half = Metrics.mark / 2, center = CGPoint(x: half, y: half)
                path.move(to: center)
                path.addArc(
                    center: center, radius: half - Metrics.lineGap, startAngle: .degrees(-90),
                    endAngle: .degrees(360 * part - 90), clockwise: false)
            }
            .fill()
        }
        .frame(width: Metrics.mark, height: Metrics.mark).accessibilityHidden(true)
    }
}

/// The line unfolded: the goal in full, the plan part by part, the agents, and the commands.
private struct ChatNowParts: View {
    let aims: ChatAims?, team: [(helper: ChatHelper, turn: String)], model: ChatModel

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if let goal = aims?.goal {
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    head(String(localized: "Goal")) {
                        ChatGoalTime(goal: goal, runs: model.goalRuns)
                        if let tokens = goal.tokens {
                            if goal.paused != nil || model.goalRuns && goal.since != nil { Text(verbatim: "·") }
                            Text("\(shortTokens(tokens)) tokens")
                        }
                    }
                    Text(verbatim: goal.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !plan.isEmpty || !team.isEmpty || !model.leftRunning.isEmpty { Divider() }
            }
            if !plan.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    let steps = aims?.steps ?? SessionPlan([])
                    head(String(localized: "Plan")) { Text("\(steps.done) of \(steps.items.count)") }
                    ForEach(Array(plan.enumerated()), id: \.offset) { ChatPhase(phase: $1, model: model) }
                }
                if !team.isEmpty || !model.leftRunning.isEmpty { Divider() }
            }
            if !team.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    head(String(localized: "Agents")) {
                        Text("\(team.count { model.state(of: $0.helper).works }) at work")
                    }
                    ForEach(team, id: \.helper.id) { one in
                        Button {
                            model.seeks = one.turn
                        } label: {
                            ChatTeamRow(helper: one.helper, model: model)
                        }
                        .buttonStyle(PointerButtonStyle(flush: true))
                    }
                }
                if !model.leftRunning.isEmpty { Divider() }
            }
            if !model.leftRunning.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    head(String(localized: "Commands")) { Text("\(model.leftRunning.count) running") }
                    ChatCommands(model: model)
                }
            }
        }
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.inset)
    }
    private var plan: [ChatAims.Phase] { aims?.plan ?? [] }

    private func head(_ title: String, @ViewBuilder facts: () -> some View) -> some View {
        HStack(spacing: Metrics.gapTight) {
            Text(verbatim: title).fontWeight(.semibold)
            Spacer(minLength: 0)
            Group { facts() }.foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// A part of the plan: its steps, or one line once all of them are done.
private struct ChatPhase: View {
    let phase: ChatAims.Phase, model: ChatModel

    var body: some View {
        let over = phase.done == phase.items.count
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            if let name = phase.name {
                HStack(spacing: Metrics.gap) {
                    if over { PlanMark(state: .done) }
                    ChatSaid(name, model).fontWeight(over ? .regular : .medium)
                        .foregroundStyle(over ? .secondary : .primary).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(phase.done) of \(phase.items.count)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if phase.name == nil || !over {
                ForEach(phase.items.indices, id: \.self) { ChatPlanStep(item: phase.items[$0], model: model) }
            }
        }
        .padding(.top, phase.name == nil ? 0 : Metrics.gapTight)
    }
}

/// An agent in the unfolded line: its task, what it does, beside it or else under it, and for how long.
private struct ChatTeamRow: View {
    let helper: ChatHelper, model: ChatModel

    var body: some View {
        let state = model.state(of: helper)
        let task = ChatSaid(helper.task, model).fontWeight(.medium).lineLimit(1)
            .foregroundStyle(state.works ? .primary : .secondary)
        let does = Text(verbatim: does(state)).lineLimit(1)
            .foregroundStyle(state.asks ? Color.textOrange : .secondary)
        HStack(alignment: .top, spacing: Metrics.gap) {
            ChatHelperMark(state: state).frame(width: Metrics.mark, height: ChatText.of(Metrics.iconSlot))
                .accessibilityHidden(true)   // the words say it
            // By the task's length alone: what it does changes all the time, and the row would jump with it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.gap) {
                    task.fixedSize()
                    does.frame(idealWidth: ChatText.of(Metrics.wordsRoom), maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    task
                    does
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ChatHelperTime(helper: helper, state: state)
        }
        .padding(.vertical, Metrics.gapTight)   // two lines stand closer to each other than to the next agent's
        .contentShape(Rectangle())
    }

    private func does(_ state: ChatHelperState) -> String {
        switch state {
        case .working: model.does(helper, state) ?? " "   // as tall as words, so the row doesn't grow with the first
        case .done: String(localized: "Done")
        case .failed, .left: state.words ?? ""
        }
    }
}
