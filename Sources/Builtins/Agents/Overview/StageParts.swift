import Core
import DesignKit
import KelpKit
import SwiftUI

/// The frame of a page that stands in the list's place: what it is and the way back, the thing itself, and what can be
/// done about it at the foot, which stays in sight.
struct StageFrame<Head: View, Content: View, Foot: View>: View {
    @ViewBuilder let head: () -> Head
    @ViewBuilder let content: () -> Content
    @ViewBuilder let foot: () -> Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head().inColumn().padding(.top, Metrics.inset)
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.inset) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading).inColumn()
                    .padding(.top, Metrics.gapWide).padding(.bottom, Metrics.pageTop)
            }
            if Foot.self != EmptyView.self {
                Divider()
                FootLayout { foot() }.frame(maxWidth: .infinity, alignment: .trailing).inColumn()
                    .padding(.vertical, Metrics.gapWide)
            }
        }
    }
}

/// What waits for the user, as the last message of its conversation: who asks, what, and the answers under it.
struct TalkAsk: View {
    let stage: Stage, need: OverviewNeed
    /// ↩ gives the main answer of the last one only.
    let isLast: Bool
    /// The message over it is by the same one, so it goes on from that.
    var goesOn = false

    var body: some View {
        TalkFrame(stage: stage, who: who, chat: chat?.id, time: need.since, hasHead: !goesOn) {
            VStack(alignment: .leading, spacing: Metrics.inset) { question }.disabled(stage.answers.sent(need))
        }
        .environment(\.isMainAsk, isLast)
    }

    static func who(_ need: OverviewNeed, _ app: AppModel) -> TalkLine.Who {
        switch need {
        case .goal: .manager
        case .draft(_, let task): .agent(task.agent(in: app))
        case .chat(let chat): chat.role == .overview ? .manager : .agent(chat.agent ?? "")
        }
    }
    private var who: TalkLine.Who { Self.who(need, stage.app) }
    private var chat: Session? {
        switch need {
        case .goal: stage.app.workbench.overviewChat
        case .draft(_, let task): stage.app.chat(of: task)
        case .chat(let chat): chat
        }
    }

    @ViewBuilder private var question: some View {
        switch need {
        case .goal(let tree, _) where need.isNewTasks:
            NewTasks(app: stage.app, tree: tree) { choice in
                stage.answer(need) { [app = stage.app] in await NewTasks.tell(choice, of: tree, app) }
            }
        case .goal(let tree, let ask): GoalAsks(stage: stage, need: need, tree: tree, ask: ask)
        case .draft(let tree, let task): DraftAsks(stage: stage, need: need, tree: tree, task: task)
        case .chat(let chat) where chat.stoppedAtLimit: ChatAtLimit(stage: stage, need: need, session: chat)
        case .chat(let chat):
            if chat.followAsks, let follow = chat.follow {
                ChatToMerge(stage: stage, need: need, session: chat, follow: follow)
            } else {
                ChatAsks(stage: stage, need: need, session: chat)
            }
        }
    }
}

extension EnvironmentValues {
    /// Whether ↩ gives this question's main answer.
    @Entry var isMainAsk = true
}

/// The answers under a question, the main one first.
struct AskButtons<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { PictureRows { content() } }
}

/// What can be done about something: the field and the buttons in a row, or one under another where they don't fit,
/// always at the right. As one layout does both, a button that comes or goes leaves the field its keyboard.
struct FootLayout: Layout {
    private var gap: CGFloat { Metrics.gapWide }

    /// Each one's size and whether they stand in a row, for the room there is. In a row the field, the only one that
    /// can grow, gets what is left.
    private func plan(_ width: CGFloat?, _ parts: Subviews) -> (sizes: [CGSize], inRow: Bool) {
        var sizes = parts.map { $0.sizeThatFits(.unspecified) }
        let least = sizes.reduce(0) { $0 + $1.width } + gap * CGFloat(max(parts.count - 1, 0))
        let room = width.flatMap { $0.isFinite ? $0 : nil } ?? least
        guard least <= room else {
            return (parts.map { $0.sizeThatFits(.init(width: room, height: nil)) }, false)
        }
        if let field = parts.indices.first(where: { parts[$0].sizeThatFits(.infinity).width > sizes[$0].width }) {
            sizes[field].width += room - least
        }
        return (sizes, true)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (sizes, inRow) = plan(proposal.width, subviews), gaps = gap * CGFloat(max(sizes.count - 1, 0))
        let widths = sizes.map(\.width), heights = sizes.map(\.height)
        return inRow
            ? CGSize(width: widths.reduce(gaps, +), height: heights.max() ?? 0)
            : CGSize(width: widths.max() ?? 0, height: heights.reduce(gaps, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (sizes, inRow) = plan(bounds.width, subviews)
        var at = CGPoint(x: bounds.minX, y: bounds.minY)
        let line = min(bounds.height, Metrics.rowMenu)   // the buttons stay by the field's last line
        for (part, size) in zip(subviews, sizes) {
            if inRow {
                let middle = bounds.maxY - max(size.height, line) / 2
                part.place(at: CGPoint(x: at.x, y: middle), anchor: .leading, proposal: .init(size))
                at.x += size.width + gap
            } else {
                part.place(at: CGPoint(x: bounds.maxX, y: at.y), anchor: .topTrailing, proposal: .init(size))
                at.y += size.height + gap
            }
        }
    }
}

/// A page's first line: the agent's logo, what this is, and at the right the ways out of it.
struct StageHead: View {
    let app: AppModel
    var agent: String?
    let words: String
    /// Opens the chat it is about.
    var chat: (() -> Void)?
    /// Goes back to the list.
    let back: () -> Void

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            if let agent { AgentLogo(app: app, agent: agent) }
            Text(verbatim: words).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Metrics.gapWide)
            Group {
                if let chat { Button("Chat", action: chat) }
                Button("Close", action: back)
            }
            .buttonStyle(PointerButtonStyle()).fixedSize()
        }
        .font(.ui(TextSize.body)).foregroundStyle(.secondary)
        .frame(minHeight: TextSize.of(Metrics.control))
    }
}

/// The name of what a page is about.
struct StageTitle: View {
    let words: String
    var body: some View {
        Text(verbatim: words).font(.ui(TextSize.title, weight: .bold)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}

/// A line in full: what is said about something under its name.
struct StageWords: View {
    private static let widest: CGFloat = 760   // a longer line is hard to read
    let words: String
    var quiet = false
    var body: some View {
        Text(verbatim: words).font(.ui(TextSize.reading)).foregroundStyle(quiet ? .secondary : .primary)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: TextSize.of(Self.widest), alignment: .leading)
    }
}

/// What an agent wants to do, letter for letter.
struct StageCode: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.uiMono(TextSize.body)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
            .frame(maxWidth: .infinity, alignment: .leading).groupCard()
    }
}

/// The one answer that moves things on, which ↩ gives too while the page has the keyboard.
struct MainButton: View {
    let title: String, act: () -> Void
    init(_ title: String, act: @escaping () -> Void) { (self.title, self.act) = (title, act) }
    @Environment(\.isMainAsk) private var isMain
    var body: some View {
        if isMain { main } else { Button(title, action: act).controlSize(.large).fixedSize() }
    }
    private var main: some View {
        Button(action: act) {
            HStack(spacing: Metrics.gap) {
                Text(verbatim: title)
                Image(systemName: "return").font(.symbol(Metrics.iconTiny)).opacity(Metrics.tabDim)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).fixedSize()
    }
}

/// Another answer beside the main one.
struct OtherButton: View {
    let title: String, act: () -> Void
    init(_ title: String, act: @escaping () -> Void) { (self.title, self.act) = (title, act) }
    var body: some View {
        Button(title, action: act).buttonStyle(PointerButtonStyle()).foregroundStyle(.secondary)
            .font(.ui(TextSize.body)).fixedSize().frame(minHeight: Metrics.sendButton)
    }
}

/// The answers to choose from, A, B, C, side by side where there is room. After ": " stands what follows from one.
struct StageChoices: View {
    let choices: [String]
    var picked: String?
    /// Their words in the reader's language, by what they are.
    var said: [String: String] = [:]
    let wide: Bool
    /// How a choice reads here, for one that Kelp itself offers.
    var words: (String) -> String = { $0 }
    let pick: (String) -> Void

    var body: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: Metrics.gapWide, alignment: .top),
            count: wide ? min(max(choices.count, 1), 3) : 1)
        LazyVGrid(columns: columns, spacing: Metrics.gapWide) {
            ForEach(Array(choices.enumerated()), id: \.offset) { at, choice in
                Choice(letter: Self.letter(at), choice: AskTold.answer(words(choice), said), picked: choice == picked) {
                    pick(choice)
                }
            }
        }
    }

    static func letter(_ at: Int) -> String { UnicodeScalar(65 + at % 26).map(String.init) ?? "" }
    /// "Black: saves the most power" is the answer and what follows from it.
    static func parts(_ choice: String) -> (name: String, why: String?) {
        guard let colon = choice.range(of: ": "), colon.upperBound < choice.endIndex else { return (choice, nil) }
        return (String(choice[..<colon.lowerBound]), String(choice[colon.upperBound...]))
    }

    private struct Choice: View {
        let letter: String, choice: String, picked: Bool, pick: () -> Void
        @State private var hovered = false
        var body: some View {
            let (name, why) = StageChoices.parts(choice)
            Button(action: pick) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Text(verbatim: letter).foregroundStyle(.tertiary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Metrics.lineGap) {
                        Text(verbatim: name).font(.ui(TextSize.body, weight: .medium))
                        if let why { Text(verbatim: why).font(.ui(TextSize.row)).foregroundStyle(.secondary) }
                    }
                    .multilineTextAlignment(.leading)
                }
                .font(.ui(TextSize.body))
                .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(
                ChoiceCardStyle(
                    ground: picked ? Color.accentColor.opacity(Metrics.unlit) : Color(nsColor: .fillRest),
                    hovered: hovered)
            )
            .overlay {
                if picked {
                    RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: Metrics.strokeBold).allowsHitTesting(false)
                }
            }
            .onHover { hovered = $0 }
            .accessibilityElement(children: .combine).accessibilityAddTraits(picked ? .isSelected : [])
        }
    }
}
