import Core
import DesignKit
import KelpKit
import SwiftUI

/// Everything of the day under one another. What waits for the user opens in its place, and so do the steps of a task
/// at work; a goal and a chat open in the page's place.
struct OverviewList: View {
    let stage: Stage, field: OverviewField?
    /// What waits for the user and is open, by id.
    let open: String?
    private var app: AppModel { stage.app }
    private var desk: OverviewDesk { stage.desk }
    /// What was answered is its agent's again, and comes up under Working once that moves on.
    private var needs: [OverviewNeed] { desk.needs.filter { !stage.answers.sent($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.blockGap) {
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                if let field, OverviewTab.talksHere(app) {
                    NewGoal(field: field)
                } else if OverviewOffer.shows(app) {
                    OverviewOffer(app: app) { field?.focus() }
                }
                OverviewManager(stage: stage)
            }
            if let failed = stage.model.failed {
                FailureLine(failed) { [model = stage.model] in Task { await model.load(since: model.today) } }
            }
            waiting.padding(.top, Metrics.inset)
            if !desk.works.isEmpty || !desk.goals.isEmpty { working }
            if !stage.model.later.isEmpty || !desk.kept.isEmpty { later }
            if !desk.ended.isEmpty || !desk.finished.isEmpty { done }
        }
        .padding(.vertical, Metrics.emptyLift)
        .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: shown)
    }

    /// What moves the rows when it changes.
    private var shown: [String] {
        [open ?? ""] + needs.map(\.id) + desk.works.map(\.id) + (desk.goals + desk.kept + desk.ended).map(\.id)
            + desk.finished.map(\.id) + stage.place.unfolded.sorted()
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: Self.heading(needs.count)).font(.ui(TextSize.title, weight: .semibold))
                .foregroundStyle(needs.isEmpty ? Color.primary : .textOrange)
                .accessibilityAddTraits(.isHeader).padding(.horizontal, Metrics.chatGap)
                .padding(.bottom, needs.isEmpty ? 0 : Metrics.gapWide)
            ForEach(needs) { need in
                if need.id == open {
                    NeedStage(stage: stage, need: need).id(need.id).padding(.vertical, Metrics.gapTight)
                        .transition(.opacity)
                } else {
                    NeedRow(stage: stage, need: need).transition(.opacity)
                }
            }
        }
    }
    static func heading(_ count: Int) -> String {
        count == 0
            ? String(localized: "Nothing is waiting for you")
            : String(localized: "\(count) things are waiting for you")
    }

    private var working: some View {
        section(String(localized: "Working")) {
            if !desk.goals.isEmpty {   // the bars of their tasks
                HStack(spacing: Metrics.gapWide) {
                    key(.textGreen, String(localized: "merged"))
                    key(.needsYou, String(localized: "yours"))
                    key(Color(nsColor: .textBlue), String(localized: "at work"))
                }
                .font(.ui(TextSize.caption)).lineLimit(1)
            }
        } rows: {
            ForEach(desk.goals) { tree in
                GoalRow(stage: stage, tree: tree)
                ForEach(desk.works(of: tree, app)) {
                    AtWorkRow(stage: stage, work: $0).padding(.leading, Metrics.iconMenu)
                }
            }
            ForEach(desk.works) { AtWorkRow(stage: stage, work: $0) }
        }
    }

    private func key(_ color: Color, _ words: String) -> some View {
        HStack(spacing: Metrics.gapTight) {
            RoundedRectangle(cornerRadius: Metrics.markRadius).fill(color)
                .frame(width: Metrics.legendDot, height: Metrics.legendDot)
            Text(verbatim: words)
        }
    }

    private var later: some View {
        section(String(localized: "Later")) {
        } rows: {
            ForEach(desk.kept) { KeptRow(stage: stage, tree: $0) }
            ForEach(stage.model.later) { LaterRow(routine: $0, app: app, agent: stage.managerAgent) }
        }
    }

    private var done: some View {
        section(String(localized: "Done Today")) {
            Button("The day") { [place = stage.place] in place.show(.today) }.buttonStyle(PointerButtonStyle())
        } rows: {
            ForEach(desk.ended) { GoalRow(stage: stage, tree: $0) }
            FinishedChats(cards: desk.finished, app: app)
        }
    }

    private func section(
        _ title: String, @ViewBuilder _ end: () -> some View, @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.gapWide) {
                Text(title).font(.ui(TextSize.body, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Metrics.gapWide)
                end().font(.ui(TextSize.body, weight: .medium))
            }
            .foregroundStyle(.secondary).padding(.horizontal, Metrics.chatGap).padding(.bottom, Metrics.lineGap)
            rows()
        }
    }
}

/// A row of the list: whose it is, its name in full, its project, and at the right what happens and since when. Where
/// that is too much for one line, all but the name goes under it.
struct OverviewRow: View {
    let app: AppModel, agent: String?, name: String
    var weight: NSFont.Weight = .medium
    let project: String
    var does = "", color = Color.secondary
    var time = ""

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.gapWide) {
                logo
                title.fixedSize()
                place.fixedSize()
                Spacer(minLength: Metrics.gapWide)
                end
            }
            HStack(alignment: .top, spacing: Metrics.gapWide) {
                logo.padding(.top, Metrics.lineGap)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    title.lineLimit(2)
                    HStack(spacing: Metrics.gapWide) {
                        place.lineLimit(1)
                        Spacer(minLength: 0)
                        end.layoutPriority(1)
                    }
                }
            }
            .padding(.vertical, Metrics.gap)
        }
        .padding(.horizontal, Metrics.chatGap).frame(minHeight: TextSize.of(Metrics.rowCard))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    @ViewBuilder private var logo: some View { if let agent { AgentLogo(app: app, agent: agent) } }
    private var title: some View {
        Text(verbatim: name).font(.ui(TextSize.reading, weight: weight)).multilineTextAlignment(.leading)
    }
    private var place: some View {
        Text(verbatim: project).font(.ui(TextSize.body)).foregroundStyle(.secondary)
    }
    private var end: some View {
        HStack(spacing: Metrics.inset) {
            if !does.isEmpty { Text(verbatim: does).foregroundStyle(color) }
            if !time.isEmpty {
                Text(verbatim: time).monospacedDigit().foregroundStyle(.secondary)
                    .frame(minWidth: TextSize.of(Metrics.barTwoLine), alignment: .trailing)
            }
        }
        .font(.ui(TextSize.body)).lineLimit(1)
    }

    /// How long something has gone on: "6 min", "2 hr", in Kelp's language.
    static func span(_ since: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(since)
        guard seconds >= 60 else { return String(localized: "now") }
        let units: Set<Duration.UnitsFormatStyle.Unit> =
            seconds < 3600 ? [.minutes] : seconds < 86400 ? [.hours] : [.days]
        return Duration.seconds(seconds).formatted(
            .units(allowed: units, width: .abbreviated, fractionalPart: .hide(rounded: .down))
                .locale(Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")))
    }
}

/// A row that does something: lit under the pointer.
struct RowButton<Label: View>: View {
    let act: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovered = false
    var body: some View {
        Button(action: act, label: label).buttonStyle(ChoiceCardStyle(ground: .clear, hovered: hovered))
            .onHover { hovered = $0 }
    }
}

/// Something else that waits for the user. A click opens it in its place.
struct NeedRow: View {
    let stage: Stage, need: OverviewNeed

    var body: some View {
        RowButton {
            stage.place.show(need)
        } label: {
            OverviewRow(
                app: stage.app, agent: agent, name: Self.name(need), project: project, does: Self.verb(need),
                color: failed ? .textRed : .textOrange, time: OverviewRow.span(need.since))
        }
        .contextMenu { if case .goal(let tree, _) = need { StopGoal(tree: tree, app: stage.app) } }
    }

    private var agent: String? {
        switch need {
        case .goal: stage.managerAgent
        case .draft(_, let task): task.agent(in: stage.app)
        case .chat(let chat): chat.agent
        }
    }
    private var project: String {
        switch need {
        case .goal(let tree, _): stage.project(tree)
        case .draft(let tree, let task): stage.app.repo(tree.project(of: task))?.name ?? ""
        case .chat(let chat): stage.model.project(of: chat.id) ?? ""
        }
    }
    private var failed: Bool {
        if case .chat(let chat) = need { return chat.shownStatus == .error }
        return false
    }
    static func name(_ need: OverviewNeed) -> String {
        switch need {
        case .goal(let tree, _) where need.isNewTasks: NewTasks.title(tree)
        case .goal(let tree, .answer): tree.onlyQuestion.flatMap(tree.about)?.title ?? tree.name
        case .goal(let tree, _): tree.name
        case .draft(_, let task): task.title
        case .chat(let chat): chat.role == .overview ? String(localized: "Agents Overview") : chat.displayTitle
        }
    }
    /// How it stands: "Ready to merge", "Draft 2".
    static func verb(_ need: OverviewNeed) -> String {
        switch need {
        case .goal where need.isNewTasks: String(localized: "New")
        case .goal(_, .plan): String(localized: "Plan")
        case .goal(_, .changed(let count)): String(localized: "Plan, \(count) changed")
        case .goal(_, .answer): String(localized: "Asks you")
        case .goal(_, .stuck): String(localized: "Stuck")
        case .draft(_, let task) where (task.draft?.number ?? 1) > 1:
            String(localized: "Draft \(task.draft?.number ?? 1)")
        case .draft: String(localized: "Draft")
        case .chat(let chat) where chat.stoppedAtLimit: String(localized: "At its limit")
        case .chat(let chat) where chat.followAsks && chat.follow?.state == .ready:
            String(localized: "Ready to merge")
        case .chat(let chat) where chat.followAsks: String(localized: "Can’t be merged yet")
        case .chat(let chat) where chat.shownStatus == .error: String(localized: "Failed")
        case .chat: String(localized: "Asks you")
        }
    }
}

/// A goal: how far it is, and a bar for each of its tasks. A click opens it in the page's place.
struct GoalRow: View {
    let stage: Stage, tree: TaskTree
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        RowButton {
            stage.place.show(.goal(tree.id))
        } label: {
            VStack(spacing: 0) {
                OverviewRow(
                    app: stage.app, agent: stage.managerAgent, name: tree.name,
                    weight: tree.state == .done ? .regular : .medium, project: stage.project(tree),
                    does: tree.state == .done ? "" : far,
                    time: tree.state == .done ? LimitStop.clock(tree.changed ?? tree.made) : "")
                if !tasks.isEmpty, tree.state != .draft, !tree.state.isOver {
                    bars.padding(.horizontal, Metrics.chatGap).padding(.bottom, Metrics.gapWide)
                }
            }
        }
        .contextMenu { if !tree.state.isOver { StopGoal(tree: tree, app: stage.app) } }
    }

    private var far: String {
        if stage.desk.planned.contains(tree.id) { return String(localized: "Planning…") }
        return String(localized: "\(tasks.count { $0.state == .merged }) of \(tasks.count)")
    }

    /// The colours the drawing on the goal's page has, what is merged first.
    private var bars: some View {
        HStack(spacing: Metrics.lineGap) {
            ForEach(Array(Self.colors(tasks).enumerated()), id: \.offset) { _, color in
                Capsule().fill(color).frame(height: Metrics.meterThin)
            }
        }
        .accessibilityHidden(true)
    }
    static func colors(_ tasks: [TreeTask]) -> [Color] {
        let order: [(TreeTask.State, Color)] = [
            (.merged, .textGreen), (.ready, .needsYou), (.drafted, .needsYou), (.stuck, .textRed),
            (.merging, Color(nsColor: .textBlue)), (.working, Color(nsColor: .textBlue)),
            (.planned, Color(nsColor: .tertiaryLabelColor))
        ]
        return order.flatMap { state, color in Array(repeating: color, count: tasks.count { $0.state == state }) }
    }
}
