import Core
import DesignKit
import KelpKit
import SwiftUI

/// The work, beside the conversation: what waits for the user, what each agent does, what comes later and what is done.
/// A click on one opens its conversation.
struct WorkPanel: View {
    static let width: CGFloat = 348
    let stage: Stage
    private var app: AppModel { stage.app }
    private var desk: OverviewDesk { stage.desk }
    /// What was answered is its agent's again, and comes up under At Work once that moves on.
    private var needs: [OverviewNeed] { desk.needs.filter { !stage.answers.sent($0) } }

    private enum Part { case needs, work, later, done }
    private var parts: [Part] {
        [
            needs.isEmpty ? nil : .needs, desk.goals.isEmpty && desk.works.isEmpty ? nil : .work,
            desk.kept.isEmpty && stage.model.later.isEmpty ? nil : .later,
            desk.ended.isEmpty && desk.finished.isEmpty ? nil : .done
        ].compactMap(\.self)
    }
    /// Whether there is anything to show in it.
    var isEmpty: Bool { parts.isEmpty && stage.model.failed == nil }

    var body: some View {
        let parts = parts
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let failed = stage.model.failed {
                    FailureLine(failed) { [model = stage.model] in Task { await model.load(since: model.today) } }
                        .padding(.top, Metrics.pageTop)
                }
                ForEach(parts, id: \.self) { part in
                    head(part, isFirst: part == parts.first)
                    VStack(alignment: .leading, spacing: [.needs, .work].contains(part) ? Metrics.radiusLG : 0) {
                        rows(part)
                    }
                }
                if parts.isEmpty {
                    Text("Nothing is at work.").font(.ui(TextSize.reading)).foregroundStyle(.secondary)
                        .frame(height: TextSize.of(TalkPage.head)).padding(.horizontal, Metrics.gapTight)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)   // with one short line too
            .padding(.horizontal, Metrics.pageTop).padding(.bottom, Metrics.pageTop)
            .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: shown)
        }
        .background(Color(nsColor: .fillRest))
    }

    /// What moves the cards when it changes.
    private var shown: [String] {
        needs.map(\.id) + desk.works.map(\.id) + (desk.goals + desk.kept + desk.ended).map(\.id)
            + desk.finished.map(\.id)
    }

    private func head(_ part: Part, isFirst: Bool) -> some View {
        HStack(spacing: Metrics.gapWide) {
            Text(verbatim: name(part))
                .font(.ui(isFirst ? TextSize.talk : TextSize.reading, weight: .semibold))
                .foregroundStyle(isFirst ? .primary : .secondary).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Metrics.gapWide)
            if part == .done {
                Button("The day") { [place = stage.place] in place.show(.today) }.buttonStyle(PointerButtonStyle())
                    .font(.ui(TextSize.body)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Metrics.gapTight)
        .frame(height: TextSize.of(isFirst ? TalkPage.head : Metrics.rowTwoLine))
        .padding(.top, isFirst ? 0 : Metrics.gapWide)
    }
    private func name(_ part: Part) -> String {
        switch part {
        case .needs: String(localized: "Needs You")
        case .work: String(localized: "At Work")
        case .later: String(localized: "Later")
        case .done: String(localized: "Done Today")
        }
    }

    @ViewBuilder private func rows(_ part: Part) -> some View {
        switch part {
        case .needs: ForEach(needs) { NeedCard(stage: stage, need: $0, isFirst: $0.id == needs.first?.id) }
        case .work:
            ForEach(desk.goals) { GoalCard(stage: stage, tree: $0) }
            ForEach(desk.works) { AgentWorkCard(stage: stage, work: $0) }
        case .later:
            ForEach(desk.kept) { KeptRow(stage: stage, tree: $0) }
            ForEach(stage.model.later) { LaterRow(routine: $0, app: app, agent: stage.managerAgent) }
        case .done:
            ForEach(desk.ended) { tree in
                OverviewRow(
                    app: app, mark: .done, name: tree.name, time: LimitStop.clock(tree.changed ?? tree.made),
                    isOpen: stage.isOpen(.goal(tree.id))
                ) { [place = stage.place] in place.show(.goal(tree.id)) }
                .help([tree.name, OverviewRow.line(tree.told ?? "")].filter { !$0.isEmpty }.joined(separator: "\n"))
            }
            FinishedChats(cards: desk.finished, stage: stage)
        }
    }
}

/// The work in one line, over the conversation of a narrow window. A click shows all of it in the conversation's place.
struct WorkLine: View {
    let stage: Stage

    var body: some View {
        let needs = stage.desk.needs.filter { !stage.answers.sent($0) }
        let words = Self.says(stage.app, needs), works = stage.desk.goals.count + stage.desk.works.count
        if words != nil || works > 0 {
            RowButton { [place = stage.place] in
                place.showsWork = true
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    if let words { Text(verbatim: words).foregroundStyle(Color.textOrange).lineLimit(1) }
                    if works > 0 { Text("\(works) at work").foregroundStyle(Color(nsColor: .textBlue)).fixedSize() }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .font(.ui(TextSize.reading)).padding(.horizontal, Metrics.inset)
                .frame(height: TextSize.of(Metrics.rowTwoLine)).contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .groupCard().padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.gapWide)
        }
    }

    /// What waits for the user, in a sentence.
    static func says(_ app: AppModel, _ needs: [OverviewNeed]) -> String? {
        guard let last = needs.last else { return nil }
        guard needs.count == 1 else { return String(localized: "\(needs.count) things are waiting for you.") }
        switch last {
        case .draft(_, let task):
            return String(localized: "\(app.catalog.name(task.agent(in: app))) has a draft for you.")
        case .chat(let chat) where chat.role != .overview && chat.followAsks:
            return String(localized: "\(app.catalog.name(chat.agent)) is ready to merge.")
        case .chat(let chat) where chat.role != .overview:
            return String(localized: "\(app.catalog.name(chat.agent)) needs you.")
        default: return String(localized: "I have something for you.")
        }
    }
}

/// A row of the panel: a logo or a mark, a name, when, and under it what there is to say.
struct OverviewRow: View {
    /// How far in the names stand.
    static var indent: CGFloat { Metrics.gapTight + TextSize.of(Metrics.iconMenu) + Metrics.gapWide }
    let app: AppModel
    var agent: String?, mark: TaskLook.Mark?
    let name: String
    var words = "", color = Color.secondary, time = ""
    /// Not looked at yet.
    var isNews = false
    /// Its conversation is open.
    var isOpen = false
    let act: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: act) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                ZStack {
                    Color.clear.frame(width: TextSize.of(Metrics.iconMenu), height: 0)
                    if let agent { AgentLogo(app: app, agent: agent, side: Metrics.appIcon) }
                    if let mark { TaskMark(mark: mark) }
                }
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text(verbatim: name).font(.ui(TextSize.reading, weight: isNews ? .semibold : .regular)).lineLimit(1)
                    if !words.isEmpty {
                        Text(verbatim: words).font(.ui(TextSize.body)).foregroundStyle(color).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text(verbatim: time).font(.ui(TextSize.body).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, Metrics.gapTight).padding(.vertical, Metrics.gapWide)
            .frame(maxWidth: .infinity, alignment: .leading)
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

/// The way to an agent's whole chat in a row's menu. One that was put away comes back with its workspace.
struct OpenChat: View {
    let chat: Session, app: AppModel
    var body: some View {
        Button(
            OverviewDesk.isPutAway(chat, app) ? String(localized: "Bring Back") : String(localized: "Open Chat")
        ) { [chat, app] in Task { await OverviewDesk.open(chat, app) } }
    }
}
