import Core
import DesignKit
import KelpKit
import SwiftUI

/// Everything of the day, at the left of the conversation that is open: the manager, what waits for the user, who is at
/// work, what comes later and what is done. A click on one opens its conversation.
struct TalkList: View {
    static let width: CGFloat = 296
    let stage: Stage
    private var app: AppModel { stage.app }
    private var desk: OverviewDesk { stage.desk }
    /// What was answered is its agent's again, and comes up under Working once that moves on.
    private var needs: [OverviewNeed] { desk.needs.filter { !stage.answers.sent($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pageTop) {
                ManagerRow(stage: stage, needs: needs)
                if let failed = stage.model.failed {
                    FailureLine(failed) { [model = stage.model] in Task { await model.load(since: model.today) } }
                }
                if !needs.isEmpty {
                    section(String(localized: "Needs You"), .textOrange) {
                        ForEach(needs) { NeedRow(stage: stage, need: $0) }
                    }
                }
                if !desk.goals.isEmpty || !desk.works.isEmpty {
                    section(String(localized: "Working")) {
                        ForEach(desk.goals) { GoalRow(stage: stage, tree: $0) }
                        ForEach(desk.works) { WorkRow(stage: stage, work: $0) }
                    }
                }
                if !stage.model.later.isEmpty || !desk.kept.isEmpty {
                    section(String(localized: "Later")) {
                        ForEach(desk.kept) { KeptRow(stage: stage, tree: $0) }
                        ForEach(stage.model.later) { LaterRow(routine: $0, app: app, agent: stage.managerAgent) }
                    }
                }
                if !desk.ended.isEmpty || !desk.finished.isEmpty { done }
            }
            .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.radiusLG)
            .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: shown)
        }
    }

    /// What moves the rows when it changes.
    private var shown: [String] {
        needs.map(\.id) + desk.works.map(\.id) + (desk.goals + desk.kept + desk.ended).map(\.id)
            + desk.finished.map(\.id)
    }

    private var done: some View {
        section(String(localized: "Done Today")) {
            Button("The day") { [place = stage.place] in place.show(.today) }.buttonStyle(PointerButtonStyle())
                .font(.ui(TextSize.body)).foregroundStyle(.secondary)
        } rows: {
            ForEach(desk.ended) { GoalRow(stage: stage, tree: $0) }
            FinishedChats(cards: desk.finished, stage: stage)
        }
    }

    private func section(
        _ title: String, _ color: Color = .secondary, @ViewBuilder _ end: () -> some View = { EmptyView() },
        @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.gapWide) {
                Text(title).font(.ui(TextSize.body, weight: .semibold)).foregroundStyle(color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Metrics.gapWide)
                end()
            }
            .padding(.horizontal, Metrics.radiusLG).padding(.bottom, Metrics.gapTight)
            rows()
        }
    }
}

/// A row of the list: whose it is, its name, and under it the last that was said there and when.
struct OverviewRow: View {
    /// How far in the names stand.
    static var indent: CGFloat { Metrics.radiusLG + TextSize.of(Metrics.iconMenu) + Metrics.inset }
    let app: AppModel, agent: String?, name: String
    var words = "", color = Color.secondary, time = ""
    /// Its conversation is open.
    var isOpen = false
    let act: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: Metrics.inset) {
                ZStack {
                    Color.clear.frame(width: TextSize.of(Metrics.iconMenu), height: 0)
                    if let agent { AgentLogo(app: app, agent: agent, side: Metrics.iconMenu) }
                }
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    Text(verbatim: name).font(.ui(TextSize.body, weight: .semibold)).lineLimit(1)
                    if !words.isEmpty || !time.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                            Text(verbatim: words).font(.ui(TextSize.body)).foregroundStyle(color).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(verbatim: time).font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                }
            }
            .padding(Metrics.radiusLG).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(ChoiceCardStyle(ground: isOpen ? Color(nsColor: .fillSelected) : .clear, hovered: hovered))
        .onHover { hovered = $0 }
        .help(words.isEmpty ? name : name + "\n" + words)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    /// What was said, in the one line a row has for it.
    static func line(_ words: String) -> String {
        words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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

/// A row or a card that does something: lit under the pointer.
struct RowButton<Label: View>: View {
    let act: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovered = false
    var body: some View {
        Button(action: act, label: label).buttonStyle(ChoiceCardStyle(ground: .clear, hovered: hovered))
            .onHover { hovered = $0 }
    }
}

/// The manager: how many things wait for the user, or what is with it itself. Its logo has the menu of who it is.
struct ManagerRow: View {
    let stage: Stage, needs: [OverviewNeed]

    var body: some View {
        let (words, time) = Self.says(stage.app, needs)
        OverviewRow(
            app: stage.app, agent: nil, name: String(localized: "Manager"), words: words,
            time: time.map { LimitStop.clock($0) } ?? "", isOpen: stage.isOpen(.manager) || stage.isOpen(.chat)
        ) { [place = stage.place] in place.show(.manager) }
        .overlay(alignment: .leading) {
            OverviewMenu.Button(app: stage.app) { [place = stage.place] in place.show($0) }.fixedSize()
                .padding(.leading, Metrics.radiusLG)
        }
    }

    static func says(_ app: AppModel, _ needs: [OverviewNeed]) -> (words: String, time: Date?) {
        if app.settings[SettingKeys.overviewTalk] == "off" { return (String(localized: "Off"), nil) }
        let chat = app.workbench.overviewChat
        if chat?.shownStatus == .working { return (OverviewWork.does(chat), chat?.since) }
        if ManagerPause.isPaused(app) {
            return (String(localized: "Paused. What runs finishes, nothing new starts."), nil)
        }
        if chat?.shownStatus == .error, let chat { return (chat.statusWords, chat.since) }
        guard let last = needs.max(by: { $0.since < $1.since }) else {
            return (String(localized: "Nothing is waiting for you."), chat?.since)
        }
        guard needs.count == 1 else {
            return (String(localized: "\(needs.count) things are waiting for you."), last.since)
        }
        switch last {
        case .draft(_, let task):
            return (String(localized: "\(app.catalog.name(task.agent(in: app))) has a draft for you."), last.since)
        case .chat(let chat) where chat.role != .overview && chat.followAsks:
            return (String(localized: "\(app.catalog.name(chat.agent)) is ready to merge."), last.since)
        case .chat(let chat) where chat.role != .overview:
            return (String(localized: "\(app.catalog.name(chat.agent)) needs you."), last.since)
        default: return (String(localized: "I have something for you."), last.since)
        }
    }
}

/// Something that waits for the user, with its question in orange.
struct NeedRow: View {
    let stage: Stage, need: OverviewNeed

    var body: some View {
        let app = stage.app
        OverviewRow(
            app: app, agent: agent, name: Self.name(need), words: OverviewRow.line(Self.asks(need, app)),
            color: failed ? .textRed : .textOrange, time: LimitStop.clock(need.since),
            isOpen: !need.isNewTasks && stage.isOpen(OverviewPlace.Page(need, app))
        ) { [place = stage.place] in place.show(need, app) }
        .contextMenu {
            if case .goal(let tree, _) = need { StopGoal(tree: tree, app: app) }
            if case .chat(let chat) = need { OpenChat(chat: chat, app: app) }
        }
    }

    private var agent: String? {
        switch need {
        case .goal: stage.managerAgent
        case .draft(_, let task): task.agent(in: stage.app)
        case .chat(let chat): chat.agent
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
        case .chat(let chat): chat.role == .overview ? String(localized: "Manager") : chat.displayTitle
        }
    }
    /// What the user is asked: the question itself, where there is one.
    @MainActor static func asks(_ need: OverviewNeed, _ app: AppModel) -> String {
        switch need {
        case .goal(let tree, .plan):
            let titles = tree.tasks.filter { $0.state != .dropped }.map(\.title)
            if titles.isEmpty { return String(localized: "Needs a word from you") }
            return need.isNewTasks
                ? titles.joined(separator: ", ") : String(localized: "\(titles.count) tasks. Start them?")
        case .goal(_, .changed(let count)): return String(localized: "Plan, \(count) changed")
        case .goal(let tree, .answer): return tree.openQuestions.first?.shown ?? ""
        case .goal(let tree, .stuck):
            let stuck = tree.tasks.first { $0.state == .stuck }
            return String(localized: "Stuck") + (stuck?.note.map { ": " + $0 } ?? "")
        case .draft(_, let task): return task.draft?.words ?? ""
        case .chat(let chat) where chat.stoppedAtLimit: return String(localized: "At its limit")
        case .chat(let chat) where chat.followAsks && chat.follow?.state == .ready:
            return String(localized: "Ready to merge") + (chat.summary.isEmpty ? "" : ". " + chat.summary)
        case .chat(let chat) where chat.followAsks: return String(localized: "Can’t be merged yet")
        case .chat(let chat) where chat.summary.isEmpty: return chat.statusWords
        case .chat(let chat):
            let (title, detail) = chat.asksPermission ? StripModel.permission(chat.summary) : (chat.summary, nil)
            return [title, detail].compactMap(\.self).joined(separator: " ")
        }
    }
}

/// A goal, the last that was said at it, and its tasks on a line with where each is.
private struct GoalRow: View {
    let stage: Stage, tree: TaskTree
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        let (words, time) = says, does = words.isEmpty ? self.does : nil
        VStack(alignment: .leading, spacing: 0) {
            OverviewRow(
                app: stage.app, agent: stage.managerAgent, name: tree.name, words: does ?? words,
                color: does == nil ? .secondary : Color(nsColor: .textBlue),
                time: time.map { LimitStop.clock($0) } ?? "", isOpen: stage.isOpen(.goal(tree.id))
            ) { [place = stage.place] in place.show(.goal(tree.id)) }
            .contextMenu { if !tree.state.isOver { StopGoal(tree: tree, app: stage.app) } }
            if tree.isStarted, !tree.state.isOver {
                ForEach(tasks) { task in
                    RailRow(
                        stage: stage, tree: tree, task: task, isFirst: task.id == tasks.first?.id,
                        isLast: task.id == tasks.last?.id)
                }
            }
        }
    }

    /// What the first of its agents at work does, while nobody said anything yet.
    private var does: String? {
        tasks.lazy.map { ($0, TaskLook($0, in: tree, stage)) }.first { $0.1.mark == .works }.map { task, look in
            "\(stage.app.catalog.name(task.agent(in: stage.app))): \(look.words)"
        }
    }
    private var says: (words: String, time: Date?) {
        if tree.state == .done { return (OverviewRow.line(tree.told ?? ""), tree.changed ?? tree.made) }
        if stage.desk.planned.contains(tree.id) { return (String(localized: "Planning…"), tree.asked ?? tree.made) }
        let app = stage.app
        let said = tasks.compactMap { app.chat(of: $0) }.filter { !$0.summary.isEmpty }.max { $0.since < $1.since }
        guard let said else { return (OverviewRow.line(tree.told ?? ""), tree.changed) }
        return ("\(app.catalog.name(said.agent)): \(OverviewRow.line(said.summary))", said.since)
    }
}

/// A task under its goal: a mark on the line that joins them, and its name.
private struct RailRow: View {
    private static let height: CGFloat = 26
    let stage: Stage, tree: TaskTree, task: TreeTask, isFirst: Bool, isLast: Bool
    @State private var hovered = false

    var body: some View {
        let look = TaskLook(task, in: tree, stage), page = OverviewPlace.Page.task(tree.id, task.id)
        Button { [place = stage.place] in
            place.show(page)
        } label: {
            HStack(spacing: Metrics.inset) {
                TaskMark(mark: look.mark).frame(width: TextSize.of(Metrics.iconMenu)).frame(maxHeight: .infinity)
                    .background {
                        VStack(spacing: Metrics.iconPoint + 2 * Metrics.lineGap) {
                            line(isFirst)
                            line(isLast)
                        }
                    }
                Text(verbatim: task.title).font(.ui(TextSize.body)).lineLimit(1)
                    .foregroundStyle([.done, .waits].contains(look.mark) ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Metrics.radiusLG).frame(height: TextSize.of(Self.height))
            .contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityValue(look.words)
        }
        .buttonStyle(
            ChoiceCardStyle(
                ground: stage.isOpen(page) ? Color(nsColor: .fillSelected) : .clear, hovered: hovered)
        )
        .onHover { hovered = $0 }
        .help(task.title + "\n" + look.words)
        .contextMenu { if let chat = stage.app.chat(of: task) { OpenChat(chat: chat, app: stage.app) } }
    }

    private func line(_ isEnd: Bool) -> some View {
        Rectangle().fill(isEnd ? Color.clear : Color(nsColor: .separatorColor)).frame(width: Metrics.stroke)
            .frame(maxHeight: .infinity)
    }
}

/// A chat or a task at work beside the goals, and what it does now.
private struct WorkRow: View {
    let stage: Stage, work: OverviewWork
    private var app: AppModel { stage.app }

    var body: some View {
        let page = page
        OverviewRow(
            app: app, agent: work.agent(app), name: work.task?.title ?? work.session?.displayTitle ?? "",
            words: asks ? String(localized: "Needs you") : work.does(stage.desk.lines),
            color: asks ? .textOrange : Color(nsColor: .textBlue),
            time: work.since.map { LimitStop.clock($0) } ?? "", isOpen: stage.isOpen(page)
        ) { [place = stage.place] in place.show(page) }
        .contextMenu { menu }
    }

    private var asks: Bool { work.session.map { [.waiting, .error].contains($0.shownStatus) } == true }
    private var page: OverviewPlace.Page {
        if let tree = work.tree, let task = work.task { return .task(tree.id, task.id) }
        return work.session.map { .lone($0.id) } ?? .manager
    }

    @ViewBuilder private var menu: some View {
        if let session = work.session {
            OpenChat(chat: session, app: app)
            if session.followed {
                Button(String(localized: "Stop Following")) {
                    Task { await app.call(SessionFollow(id: session.id, on: false)) }
                }
            }
            if session.continueAt != nil {
                Button(String(localized: "Cancel")) {
                    Task { await app.call(SessionContinueAt(id: session.id, at: nil)) }
                }
            }
        }
    }
}

/// The way to an agent's whole chat in a row's menu. One that was put away comes back with its workspace.
struct OpenChat: View {
    let chat: Session, app: AppModel
    var body: some View {
        Button(
            OverviewDesk.isPutAway(chat, app) ? String(localized: "Bring Back") : String(localized: "Open Chat")
        ) { [chat, app] in Task { await OverviewDesk.open(chat, app) } }
    }
}
