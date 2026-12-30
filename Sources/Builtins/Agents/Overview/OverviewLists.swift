import Core
import DesignKit
import KelpKit
import SwiftUI

/// The lists beside the stage: what needs the user, who is at work, what comes later and what is done. A click on a
/// question or a goal puts it on the stage, one on a chat opens it.
struct OverviewLists: View {
    static let column: CGFloat = 326
    let stage: Stage, field: OverviewField?
    /// The one shown on the stage, by id.
    let shown: String?
    private var app: AppModel { stage.app }
    private var desk: OverviewDesk { stage.desk }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.blockGap) {
            if let field, OverviewTab.talksHere(app) {
                NewGoal(field: field)
            } else if OverviewOffer.shows(app) {
                OverviewOffer(app: app) { field?.focus() }
            }
            if let failed = stage.model.failed {
                FailureLine(failed) { [model = stage.model] in Task { await model.load(since: model.today) } }
            }
            if !desk.needs.isEmpty { needs }
            if desk.atWork > 0 || !desk.goals.isEmpty { working }
            if !stage.model.later.isEmpty || !desk.kept.isEmpty { later }
            done
        }
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var needs: some View {
        section(String(localized: "Needs You"), desk.needs.count, ink: .textOrange) {
            ForEach(desk.needs) { need in
                NeedRow(need: need, app: app, selected: need.id == shown) { [place = stage.place] in place.show(need) }
                    .disabled(stage.answers.sent(need))
            }
        }
    }

    private var working: some View {
        section(String(localized: "Working"), desk.atWork) {
            HStack(spacing: Metrics.gapWide) {
                if !desk.goals.isEmpty {   // the bars of their tasks
                    key(.textGreen, String(localized: "merged"))
                    key(.needsYou, String(localized: "yours"))
                    key(Color(nsColor: .textBlue), String(localized: "at work"))
                }
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
        } rows: {
            ForEach(desk.goals) { goal($0) }
            if !desk.singles.isEmpty || !desk.next.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if !desk.goals.isEmpty {
                        HStack {
                            Text("Single tasks").font(.ui(TextSize.row, weight: .semibold))
                            Spacer(minLength: Metrics.gapWide)
                            Text(verbatim: "\(desk.singles.count + desk.next.count)").foregroundStyle(.secondary)
                        }
                        .font(.ui(TextSize.caption).monospacedDigit())
                        .padding(.horizontal, Metrics.gap).frame(minHeight: TextSize.of(Metrics.row))
                    }
                    ForEach(desk.singles) { AtWorkRow(name: $0.session.displayTitle, session: $0.session, app: app) }
                    ForEach(desk.next) {
                        AtWorkRow(name: $0.title, session: nil, app: app, waits: $0.state == .planned)
                    }
                }
            }
        }
    }

    private func key(_ color: Color, _ words: String) -> some View {
        HStack(spacing: Metrics.gapTight) {
            RoundedRectangle(cornerRadius: Metrics.markRadius).fill(color)
                .frame(width: Metrics.legendDot, height: Metrics.legendDot)
            Text(verbatim: words)
        }
    }

    private func goal(_ tree: TaskTree) -> some View {
        GoalRow(tree: tree, app: app, planned: desk.planned.contains(tree.id), selected: tree.id == shown) {
            [place = stage.place] in place.show(.goal(tree.id))
        }
    }

    private var later: some View {
        section(String(localized: "Later"), stage.model.later.count + desk.kept.count) {
            ForEach(desk.kept) { tree in
                KeptRow(tree: tree, project: stage.project(tree), app: app, selected: tree.id == shown) {
                    [place = stage.place] in place.show(.goal(tree.id))
                }
            }
            ForEach(stage.model.later) { LaterRow(routine: $0, app: app, agent: stage.managerAgent) }
        }
    }

    private var done: some View {
        section(String(localized: "Done Today"), desk.ended.count + desk.finished.count) {
            Button("The day") { [place = stage.place] in place.show(.today) }
                .buttonStyle(PointerButtonStyle()).font(.ui(TextSize.caption, weight: .medium))
                .foregroundStyle(.secondary)
        } rows: {
            ForEach(desk.ended) { goal($0) }
            FinishedChats(cards: desk.finished, app: app)
        }
    }

    private func section(
        _ title: String, _ count: Int, ink: Color = .primary, @ViewBuilder _ end: () -> some View = { EmptyView() },
        @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            HStack(spacing: Metrics.gapTight) {
                Text(title).font(.ui(TextSize.body, weight: .semibold)).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                if count > 0 { CountCapsuleView(count) }
                Spacer(minLength: Metrics.gapWide)
                end()
            }
            .padding(.leading, Metrics.gap)
            VStack(alignment: .leading, spacing: Metrics.iconGap) { rows() }
        }
    }
}

/// A place in the lists that goes on the stage: lit under the pointer, and with an orange line round it while it is
/// there.
struct StageRow<Content: View>: View {
    let selected: Bool
    /// Whether it is filled too while it is on the stage.
    var filled = false
    let show: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        Button(action: show) {
            content().padding(.horizontal, Metrics.gap).padding(.vertical, Metrics.gapTight)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(
            ChoiceCardStyle(
                ground: selected && filled ? Color(nsColor: .fillSelected) : .clear, hovered: hovered && !selected)
        )
        .overlay {
            if selected { shape.strokeBorder(Color.needsYou, lineWidth: Metrics.stroke).allowsHitTesting(false) }
        }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Something that needs the user: what to do about it, how long it has waited, and its name.
struct NeedRow: View {
    let need: OverviewNeed, app: AppModel, selected: Bool, show: () -> Void

    var body: some View {
        StageRow(selected: selected, filled: true, show: show) {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                HStack {
                    Text(verbatim: Self.verb(need)).font(.ui(TextSize.caption, weight: .semibold))
                        .foregroundStyle(failed ? Color.textRed : .textOrange)
                    Spacer(minLength: Metrics.gapWide)
                    Text(shortAgo(need.since)).font(.ui(TextSize.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: Self.name(need)).font(.ui(TextSize.body, weight: .medium))
            }
            .lineLimit(1)
        }
        .contextMenu { if case .goal(let tree, _) = need { StopGoal(tree: tree, app: app) } }
    }

    private var failed: Bool {
        if case .chat(let chat) = need { return chat.shownStatus == .error }
        return false
    }
    static func name(_ need: OverviewNeed) -> String {
        switch need {
        case .goal(let tree, _) where need.isNewTasks: NewTasks.title(tree)
        case .goal(let tree, _): tree.name
        case .chat(let chat): chat.role == .overview ? String(localized: "Agents Overview") : chat.displayTitle
        }
    }
    /// What the user does about it: "Plan", "Allow", "Merge".
    static func verb(_ need: OverviewNeed) -> String {
        switch need {
        case .goal where need.isNewTasks: String(localized: "New")
        case .goal(_, .plan): String(localized: "Plan")
        case .goal(_, .changed(let count)): String(localized: "Plan, \(count) changed")
        case .goal(_, .answer): String(localized: "Answer")
        case .goal(_, .stuck): String(localized: "Stuck")
        case .chat(let chat) where chat.stoppedAtLimit: String(localized: "Limit")
        case .chat(let chat) where chat.followAsks && chat.follow?.state == .ready: String(localized: "Merge")
        case .chat(let chat) where chat.followAsks: String(localized: "Pull request")
        case .chat(let chat) where chat.shownStatus == .error: String(localized: "Failed")
        case .chat(let chat) where StripCardKind.of(chat) == .permission: StripModel.allow(chat.summary)
        case .chat: String(localized: "Answer")
        }
    }
}

/// A goal: how far it is, a bar for each of its tasks, and those at work now.
struct GoalRow: View {
    let tree: TaskTree, app: AppModel
    /// Whether its agent is still at its tasks.
    let planned: Bool
    let selected: Bool, show: () -> Void
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StageRow(selected: false, show: show) {
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    HStack {
                        Text(verbatim: tree.name).font(.ui(TextSize.body, weight: .medium))
                        Spacer(minLength: Metrics.gapWide)
                        Text(verbatim: far).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    if !tasks.isEmpty, tree.state != .draft { bars }
                }
            }
            if !tree.state.isOver {
                ForEach(tasks.filter { $0.state == .working }) { task in
                    AtWorkRow(name: task.title, session: app.chat(of: task), app: app)
                }
            }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                    .strokeBorder(Color.needsYou, lineWidth: Metrics.stroke).allowsHitTesting(false)
            }
        }
        .contextMenu { if !tree.state.isOver { StopGoal(tree: tree, app: app) } }
    }

    private var far: String {
        if tree.state == .done { return String(localized: "Done") }
        if planned { return String(localized: "Planning…") }
        return String(localized: "\(tasks.count { $0.state == .merged }) of \(tasks.count)")
    }

    /// The colours the drawing on the stage has, what is merged first.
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
            (.merged, .textGreen), (.ready, .needsYou), (.stuck, .textRed), (.working, Color(nsColor: .textBlue)),
            (.planned, Color(nsColor: .tertiaryLabelColor))
        ]
        return order.flatMap { state, color in Array(repeating: color, count: tasks.count { $0.state == state }) }
    }
}

/// A chat at work: its name, and what it does now in blue, or in orange that it needs the user. A click opens it, and a
/// right-click ends its following or its waiting for a limit.
struct AtWorkRow: View {
    let name: String, session: Session?, app: AppModel
    /// Whether it is a task that waits for its turn.
    var waits = false

    var body: some View {
        Button {
            if let session { app.workbench.focus(session: session.id) }
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Text(verbatim: name).font(.ui(TextSize.row)).layoutPriority(1)
                HStack(spacing: Metrics.gapTight) {
                    if let agent = session?.agent { AgentLogo(app: app, agent: agent) }
                    Text(verbatim: does).font(.ui(TextSize.row))
                        .foregroundStyle(asks ? Color.textOrange : Color(nsColor: .textBlue))
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1).padding(.horizontal, Metrics.gap).frame(minHeight: TextSize.of(Metrics.row))
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true)).disabled(session == nil)
        .contextMenu {
            if let session, session.followed {
                Button(String(localized: "Stop Following")) {
                    Task { await app.call(SessionFollow(id: session.id, on: false)) }
                }
            }
            if let session, session.continueAt != nil {
                Button(String(localized: "Cancel")) {
                    Task { await app.call(SessionContinueAt(id: session.id, at: nil)) }
                }
            }
        }
    }

    private var asks: Bool { session.map { [.waiting, .error].contains($0.shownStatus) } == true }
    private var does: String {
        if asks { return String(localized: "Needs you") }
        if waits { return String(localized: "Starts next") }
        if let session, let at = LimitStop.continues(session) {
            return String(localized: "Continues at \(LimitStop.clock(at))")
        }
        return TreeDrawing.Look.does(session)
    }
}

/// The chats that finished today, three side by side, those not looked at yet in bold. The rest are behind a line.
struct FinishedChats: View {
    static let across = 3, fold = 6
    let cards: [OverviewCard], app: AppModel
    @State private var unfolded = false

    var body: some View {
        let most = FoldLine.shown(cards.count, most: max(Self.fold, cards.count { $0.session.isNews }))
        let columns = Array(repeating: GridItem(.flexible(), spacing: Metrics.gap), count: Self.across)
        LazyVGrid(columns: columns, alignment: .leading, spacing: Metrics.gapTight) {
            ForEach(unfolded ? cards : Array(cards.prefix(most))) { FinishedChat(card: $0, app: app) }
        }
        if cards.count > most {
            FoldLine(
                rest: unfolded ? 0 : cards.count - most, indent: Metrics.gap, height: TextSize.of(Metrics.row)
            ) {
                unfolded.toggle()
            }
        }
    }
}

/// A chat that finished: its name, and its project with when it was. Its last words and what it changed are in its
/// tooltip.
struct FinishedChat: View {
    let card: OverviewCard, app: AppModel
    private var s: Session { card.session }

    var body: some View {
        Button {
            app.workbench.focus(session: s.id)
        } label: {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: name).font(.ui(TextSize.row, weight: s.isNews ? .news : .medium))
                Text(verbatim: "\(card.project), \(LimitStop.clock(s.since))").font(
                    .ui(TextSize.caption).monospacedDigit()
                )
                .foregroundStyle(.secondary)
            }
            .lineLimit(1).padding(.leading, Metrics.gap).padding(.vertical, Metrics.gapTight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .help([name, Self.changed(card), Self.says(card)].filter { !$0.isEmpty }.joined(separator: "\n"))
        .contextMenu {
            if Self.follows(card, app.sessions) {
                Button(String(localized: "Follow to Merge")) { Task { await app.call(SessionFollow(id: s.id)) } }
            }
        }
    }

    private var name: String { s.role == .overview ? String(localized: "Agents Overview") : s.displayTitle }

    /// Whether it can be told to see its pull request through: open on GitHub, no draft, and no other chat's already.
    static func follows(_ card: OverviewCard, _ chats: [Session]) -> Bool {
        guard let pr = card.pr, pr.state == "OPEN", !pr.isDraft, pr.url.contains("/pull/"), card.session.isAgent
        else { return false }
        return !chats.contains { $0.follow?.url == pr.url && $0.status != .exited }
    }
    /// Its branch, and its pull request or the lines it changed: "tide · night, #12".
    static func changed(_ card: OverviewCard) -> String {
        let place = place(card.project, card.branch)
        if let pr = card.pr { return place + ", #\(pr.number)" }
        return card.added + card.removed > 0 ? place + ", +\(card.added) −\(card.removed)" : place
    }
    /// The chat's last words, and how many checks of its pull request failed.
    static func says(_ card: OverviewCard) -> String {
        let s = card.session
        if let hit = s.limitHit { return String(localized: "Limit · \(hit.resets ?? "")") }
        guard let pr = card.pr, pr.state == "OPEN", pr.checks.failed > 0 else { return s.summary }
        let all = pr.checks.passed + pr.checks.failed + pr.checks.pending
        let failed = String(localized: "\(pr.checks.failed) of \(all) checks failed.")
        guard let last = s.summary.last else { return failed }
        return s.summary + (last.isPunctuation ? " " : ". ") + failed
    }
    /// "webshop · emails": a branch that is the project's main one says nothing.
    static func place(_ project: String, _ branch: String?) -> String {
        [project, branch ?? ""].filter { !$0.isEmpty && !["main", "master"].contains($0) }.joined(separator: " · ")
    }
}
