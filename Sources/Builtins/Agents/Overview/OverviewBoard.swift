import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// The overview's figures on one plate, with a rule between neighbours, as the Usage tab's.
struct OverviewPlate: View {
    private static let meterWidth: CGFloat = 110   // a figure's meter
    struct Stat: Identifiable {
        var value: String
        var orange = false
        var added: Int?, removed: Int?
        var note: String
        var meter: Double?
        var id: String { value + note }
        init(
            value: String, orange: Bool = false, added: Int? = nil, removed: Int? = nil, note: String,
            meter: Double? = nil
        ) {
            (self.value, self.orange, self.added, self.removed, self.note, self.meter) =
                (value, orange, added, removed, note, meter)
        }
    }
    let stats: [Stat]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { i, stat in
                if i > 0 { Divider() }
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    figure(stat).font(.ui(TextSize.title, weight: .semibold).monospacedDigit()).lineLimit(1)
                    Text(stat.note).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(2)
                    if let used = stat.meter { Meter(used: used).frame(width: Self.meterWidth).padding(.top, 4) }
                }
                .padding(Metrics.inset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous).fill(Color(nsColor: .fillRest)))
    }

    @ViewBuilder private func figure(_ stat: Stat) -> some View {
        if let added = stat.added, let removed = stat.removed {
            Text("+\(added)").foregroundStyle(Color.textGreen)
                + Text(verbatim: " −\(removed)").foregroundStyle(Color.textRed)
        } else {
            Text(stat.value).foregroundStyle(stat.orange ? Color.textOrange : .primary)
        }
    }
}

/// A plan's bar: grey, orange when it is nearly used up.
struct Meter: View {
    private static let height: CGFloat = 4   // the meter's bar
    let used: Double
    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(nsColor: .quaternaryLabelColor))
                Capsule().fill(used >= Insight.nearLimit ? Color.orange : Color.secondary)
                    .frame(width: box.size.width * min(1, max(0, used)))
            }
        }
        .frame(height: Self.height)
    }
}

/// The board: one column per stage, each chat a card. A chat that asks stands first in its column and glows, rather
/// than moving to a column of its own, so a card moves only as its work does.
struct OverviewBoard: View {
    private static let cardNarrowest: CGFloat = 200   // the least a card narrows to
    let cards: [OverviewCard]
    let hours: (from: Date, to: Date)
    let app: AppModel
    let answer: (Session) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gapWide) {
            ForEach(OverviewStage.allCases, id: \.self) { stage in
                let mine = cards.filter { $0.stage == stage }
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    // As the Tasks board heads its columns (`SectionHeading`).
                    HStack(spacing: Metrics.gap) {
                        Text(stage.title).sectionTitle()
                        Count(mine.count)
                    }
                    .padding(.horizontal, Metrics.gapTight)
                    ForEach(mine) { OverviewCardView(card: $0, hours: hours, app: app, answer: answer) }
                    // An empty column stays, so the others don't move.
                    if mine.isEmpty {
                        Text(verbatim: "—").font(.ui(TextSize.caption)).foregroundStyle(.tertiary)
                            .padding(.horizontal, Metrics.gapTight)
                    }
                }
                .padding(Metrics.gapWide)
                .frame(minWidth: Self.cardNarrowest, maxWidth: .infinity, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous).fill(Color(nsColor: .fillRest))
                )
            }
        }
        // A card moves to another column as its work does, once the board is up.
        .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: cards.map { "\($0.id)\($0.stage)" })
    }
}

/// A section's count: digits on a grey capsule, as `CountCapsule` draws it in panels.
struct Count: View {
    let n: Int
    init(_ n: Int) { self.n = n }
    var body: some View {
        let side = TextSize.of(Metrics.countCapsule)
        Text("\(n)").font(.ui(TextSize.micro, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
            .padding(.horizontal, TextSize.of(Metrics.gapTight)).frame(minWidth: side, minHeight: side)
            .background(Capsule().fill(Color(nsColor: .fillSelected)))
    }
}

/// One chat's card: what it said, its day, its figures, its pull request. A click opens the chat; under the pointer it
/// lights up, and Answer (when it asks), Open Chat and Changes take the figures' place, so the card keeps its height
/// and nothing under it moves. A chat that asks glows orange around its card.
struct OverviewCardView: View {
    private static let agentIcon: CGFloat = 13   // the agent's icon by its session's title
    private static let dayBar = CGSize(width: 128, height: 5)   // the session's day, as a line
    private static let pie: CGFloat = 11   // the context left, by its percent
    let card: OverviewCard
    let hours: (from: Date, to: Date)
    let app: AppModel
    let answer: (Session) -> Void
    @State private var hovered: Bool

    /// `hovered` draws the card as it is under the pointer (a picture of it).
    init(
        card: OverviewCard, hours: (from: Date, to: Date), app: AppModel, hovered: Bool = false,
        answer: @escaping (Session) -> Void
    ) {
        (self.card, self.hours, self.app, self.answer) = (card, hours, app, answer)
        _hovered = State(initialValue: hovered)
    }

    private var s: Session { card.session }
    private var asks: Bool { s.status == .waiting }
    private static let padding = EdgeInsets(top: 9, leading: 11, bottom: 9, trailing: 11)

    var body: some View {
        Button {
            app.workbench.focus(session: s.id)
        } label: {
            face
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .fixedSize(horizontal: false, vertical: true)   // a button's label gave way to the page's other parts
        // The actions stand over the figures' place, outside the card's button, so a click on one is its own.
        .overlay(alignment: .bottomLeading) {
            actions.padding(Self.padding).opacity(hovered ? 1 : 0).allowsHitTesting(hovered)
        }
        .opacity(card.stage == .done ? 0.6 : 1)
        .onHover { on in withAnimation(Motion.reduced ? nil : .easeOut(duration: Motion.fast)) { hovered = on } }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: Metrics.gap) {
                StatusIcon(status: s.status, of: s).frame(width: Metrics.mark, height: Metrics.mark)
                if let icon = app.catalog.icon(s.agent) {
                    Image(nsImage: icon).resizable().frame(width: Self.agentIcon, height: Self.agentIcon)
                }
                Text(s.displayTitle).font(.ui(TextSize.body, weight: .medium))
                    .foregroundStyle(asks ? Color.textOrange : .primary).lineLimit(1)
                Spacer(minLength: 4)
                if let pr = card.pr { prMark(pr) }
            }
            Text(
                [card.project, card.branch].compactMap { $0 }.filter { !$0.isEmpty && $0 != "main" }.joined(
                    separator: " · ")
            )
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            // The task the chat was started for, the person's line (☐), as the Tasks tab lists it.
            if let task = TasksEvent.task(of: s, in: app) {
                Label(task.title, systemImage: task.state == .done ? "checkmark.square" : "square")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            says.font(.ui(TextSize.row)).lineLimit(1)
            if !card.line.spans.isEmpty { time }
            // The row is as tall as the actions that take its place under the pointer.
            ZStack(alignment: .leading) {
                figures.fixedSize().opacity(hovered ? 0 : 1)
                actions.hidden()
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
            shape.fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: asks ? Color(nsColor: .systemOrange) : .clear, radius: Metrics.gap)
            shape.fill(Color(nsColor: hovered ? .fillHover : .clear))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var says: some View {
        let summary = s.summary.isEmpty ? s.status.words : s.summary
        if asks {
            Text("Asks: ").foregroundStyle(Color.textOrange).fontWeight(.medium) + Text(summary)
        } else if s.status == .error {
            Text("Failed: ").foregroundStyle(Color.textRed).fontWeight(.medium)
                + Text(summary).foregroundStyle(.secondary)
        } else if s.status == .working, let running = s.running {
            Text(running).font(.ui(TextSize.caption).monospaced()).foregroundStyle(.secondary)
        } else if let hit = s.limitHit {
            Text(String(localized: "Limit · \(hit.resets ?? "")")).foregroundStyle(.secondary)
        } else {
            Text(summary).foregroundStyle(.secondary)
        }
    }

    private var time: some View {
        HStack(spacing: Metrics.gapWide) {
            DayBar(line: card.line, from: hours.from, to: hours.to).frame(
                width: Self.dayBar.width, height: Self.dayBar.height)
            Text(shortSpan(card.line.worked, units: 2)).monospacedDigit()
            if let waits = card.line.waitsNow {
                Text("waits \(shortSpan(waits))").foregroundStyle(Color.textOrange).fontWeight(.semibold)
            }
        }
        .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
    }

    private var figures: some View {
        HStack(spacing: Metrics.gapWide + 2) {
            if card.added + card.removed > 0 {
                Text("+\(card.added)").foregroundStyle(Color.textGreen)
                    + Text(verbatim: " −\(card.removed)").foregroundStyle(Color.textRed)
            }
            if let files = card.turn?.files.count, files > 0 { Text("\(files) files") }
            if card.line.turns > 0 { Text("\(card.line.turns) turns") }
            if let subagents = s.subagentRuns?.count, subagents > 0 {
                Label("\(subagents)", systemImage: "person.2").labelStyle(.titleAndIcon)
            }
            if let context = card.context {
                HStack(spacing: 4) {
                    ContextPie(share: context).frame(width: Self.pie, height: Self.pie)
                    Text(verbatim: "\(Int((context * 100).rounded())) %")
                }
            }
        }
        .font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
    }

    private var actions: some View {
        HStack(spacing: Metrics.gap) {
            if asks { Button(String(localized: "Answer…")) { answer(s) }.buttonStyle(.borderedProminent) }
            Button(String(localized: "Open Chat")) { app.workbench.focus(session: s.id) }
            if !(card.turn?.files.isEmpty ?? true) {
                Button(String(localized: "Changes")) {
                    app.workbench.open(
                        TabURI.diff(card.folder, source: .turn, session: s.id), workspace: s.worktreeId ?? card.folder)
                }
            }
        }
        .controlSize(.small)
    }

    /// The number's colour, as everywhere a pull request shows: a draft is grey even while open.
    static func prColor(_ pr: GitHub.PullRequest) -> NSColor { .pullRequest(state: pr.state, draft: pr.isDraft) }

    private func prMark(_ pr: GitHub.PullRequest) -> some View {
        HStack(spacing: 4) {
            Text("#\(pr.number)").font(.ui(TextSize.caption, weight: .semibold))
                .foregroundStyle(Color(nsColor: Self.prColor(pr)))
            if pr.state == "OPEN", pr.checks.failed + pr.checks.passed + pr.checks.pending > 0 {
                Image(systemName: pr.checks.failed > 0 ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(pr.checks.failed > 0 ? Color.red : Color.secondary).font(.ui(TextSize.caption))
                    .accessibilityLabel(pr.checks.failed > 0 ? Text("CI failed") : Text("CI passed"))
            }
        }
    }
}

/// How full a conversation is, as the tab's context mark draws it: grey, orange when it is time to compact.
struct ContextPie: View {
    let share: Double
    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) / 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
            let color = share >= Insight.fullContext ? Color.orange : Color.secondary
            context.stroke(
                Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)),
                with: .color(Color(nsColor: .tertiaryLabelColor)))
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(
                center: c, radius: r - 0.5, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(1, share)),
                clockwise: false)
            context.fill(wedge, with: .color(color))
        }
    }
}

/// Needs Attention, beside the board: what holds the work up now, each line taking the user to its chat.
struct InsightsColumn: View {
    let insights: [Insight]
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.gap) {
                Text("Needs Attention").font(.ui(TextSize.row, weight: .semibold))
                Count(insights.count)
            }
            .padding(Metrics.inset)
            Divider()
            ForEach(insights) { line in
                Button {
                    if let id = line.session { app.workbench.focus(session: id) }
                } label: {
                    HStack(alignment: .top, spacing: Metrics.gapWide) {
                        symbol(line.kind).frame(width: Metrics.mark, height: Metrics.mark).padding(.top, 2)
                        VStack(alignment: .leading, spacing: Metrics.lineGap) {
                            Text(line.title).font(.ui(TextSize.row, weight: .medium)).foregroundStyle(color(line.kind))
                            Text(line.detail).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PointerButtonStyle(flush: true))
                Divider()
            }
        }
        // On a fill, as the page's plate.
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous).fill(Color(nsColor: .fillRest)))
    }

    @ViewBuilder private func symbol(_ kind: Insight.Kind) -> some View {
        switch kind {
        case .asks: StatusIcon(status: .waiting)
        case .failed: StatusIcon(status: .error)
        case .sameFile: Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
        case .review: Image(systemName: "eye").foregroundStyle(.secondary)
        case .context: Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
        case .limit: Image(systemName: "clock").foregroundStyle(.secondary)
        }
    }

    private func color(_ kind: Insight.Kind) -> Color {
        switch kind {
        case .asks: .textOrange
        case .failed: .textRed
        default: .primary
        }
    }
}
