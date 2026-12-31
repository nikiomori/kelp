import Core
import DesignKit
import KelpKit
import SwiftUI

/// The frame of whatever is on the stage: whose it is and where it stands among the questions, the thing itself, and
/// what can be done about it at the foot. In a wide page it has a side to itself. In a narrow one `below`, the lists,
/// follow it as the page scrolls, and its foot stays in sight until they come.
struct StageFrame<Head: View, Content: View, Foot: View>: View {
    let below: AnyView?
    @ViewBuilder let head: () -> Head
    @ViewBuilder let content: () -> Content
    @ViewBuilder let foot: () -> Foot

    var body: some View {
        if let below {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionFooters) {
                    Section {
                        top
                        page
                    } footer: {
                        bottom.background(Color(nsColor: .cardGround))
                    }
                    below
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                top
                ScrollView { page }
                bottom
            }
        }
    }

    private var top: some View {
        head().padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.inset)
    }
    private var page: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.gapWide).padding(.bottom, Metrics.pageTop)
    }
    @ViewBuilder private var bottom: some View {
        if Foot.self != EmptyView.self {
            VStack(spacing: 0) {
                Divider()
                FootLayout { foot() }.frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.gapWide)
            }
        }
    }
}

/// The stage's foot: the field and the buttons in a row, or one under another where they don't fit, always at the
/// right. As one layout does both, a button that comes or goes leaves the field its keyboard.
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
        for (part, size) in zip(subviews, sizes) {
            if inRow {
                part.place(at: CGPoint(x: at.x, y: bounds.midY), anchor: .leading, proposal: .init(size))
                at.x += size.width + gap
            } else {
                part.place(at: CGPoint(x: bounds.maxX, y: at.y), anchor: .topTrailing, proposal: .init(size))
                at.y += size.height + gap
            }
        }
    }
}

/// The stage's first line: the agent's logo, what this is, and at the right the ways out of it.
struct StageHead: View {
    let app: AppModel
    var agent: String?
    let words: String
    /// Other ways out of it, before those to its chat.
    var more: [(words: String, go: () -> Void)] = []
    /// Opens the chat it is about.
    var chat: (() -> Void)?
    var notNow: (() -> Void)?
    /// Where the question stands among the others, from 0, and what goes to another one.
    var at: (index: Int, count: Int, go: (Int) -> Void)?
    /// Leaves a page that is no question.
    var back: (words: String, go: () -> Void)?

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            if let agent { AgentLogo(app: app, agent: agent) }
            Text(verbatim: words).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Metrics.gapWide)
            Group {
                ForEach(more, id: \.words) { way in Button(way.words, action: way.go) }
                if let chat { Button("Chat", action: chat) }
                if let notNow { Button("Not Now", action: notNow) }
                if let back { Button(back.words, action: back.go) }
            }
            .buttonStyle(PointerButtonStyle()).fixedSize()
            if let at, at.count > 1 { steps(at) }
        }
        .font(.ui(TextSize.body)).foregroundStyle(.secondary)
        .frame(minHeight: TextSize.of(Metrics.control))
    }

    private func steps(_ at: (index: Int, count: Int, go: (Int) -> Void)) -> some View {
        HStack(spacing: Metrics.iconGap) {
            Button {
                at.go((at.index + at.count - 1) % at.count)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(IconButtonStyle(String(localized: "Previous"), size: .row))
            Text("\(at.index + 1) of \(at.count)").monospacedDigit()
            Button {
                at.go((at.index + 1) % at.count)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(IconButtonStyle(String(localized: "Next"), size: .row))
        }
        .fixedSize()
    }
}

/// The name of what is on the stage.
struct StageTitle: View {
    let words: String
    var body: some View {
        Text(verbatim: words).font(.ui(TextSize.title, weight: .bold)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}

/// A line of the stage in full: what is said about the thing under its name.
struct StageWords: View {
    private static let widest: CGFloat = 760   // a longer line is hard to read
    let words: String
    var quiet = false
    var body: some View {
        Text(verbatim: words).font(.ui(TextSize.body)).foregroundStyle(quiet ? .secondary : .primary)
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

/// The field at the stage's foot, which ↩ sends.
struct StageField: View {
    /// What it needs beside the buttons, however long the words in it are.
    private static let narrowest: CGFloat = 160
    let hint: String
    @Binding var words: String
    let send: () -> Void
    /// Hears when the user goes into the field and out of it.
    var typing: (Bool) -> Void = { _ in }
    @FocusState private var isFocused: Bool
    var body: some View {
        TextField(hint, text: $words).textFieldStyle(.plain).labelsHidden().font(.ui(TextSize.body)).onSubmit(send)
            .focused($isFocused).onChange(of: isFocused) { typing(isFocused) }.onDisappear { typing(false) }
            .padding(.horizontal, Metrics.inset).frame(height: TextSize.of(Metrics.rowMenu))
            .frame(minWidth: Self.narrowest, idealWidth: Self.narrowest, maxWidth: .infinity).groupCard().fieldBox()
    }
}

/// The one answer that moves things on, which ↩ gives too while the page has the keyboard.
struct MainButton: View {
    let title: String, act: () -> Void
    init(_ title: String, act: @escaping () -> Void) { (self.title, self.act) = (title, act) }
    var body: some View {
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
            .font(.ui(TextSize.body)).fixedSize()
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

extension View {
    /// The outline of a field, and of what stands in a field's place.
    func fieldBox() -> some View {
        overlay(
            RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.hairline).allowsHitTesting(false))
    }
}
