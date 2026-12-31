import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the agent asks, at the top of the field it is answered in: a permission with Deny, This Session and Allow, a
/// question with its answers, or a word that only the terminal can answer it.
struct AskCard: View {
    let model: ChatModel, session: Session, kind: StripCardKind
    /// A long command, and the lines of a change, take one part in so many of the chat's height at most.
    var part: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            switch kind {
            case .permission: permission
            case .choices(let labels):
                title(said[asks.title] ?? asks.title)
                if let detail = asks.detail { command(detail).padding(.horizontal, Metrics.gapWide) }
                asked
                VStack(spacing: 0) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                        AnswerRow(
                            key: session.keys(of: labels)[index], label: label, note: note(index, of: labels),
                            said: said, chosen: model.returnAnswers && model.chosen == index
                        ) { model.pick(index) }
                        .disabled(!model.isArmed)
                    }
                }
            case .look where model.sheet != nil:
                if let sheet = model.sheet { QuestionsCard(model: model, sheet: sheet, said: said) }
            case .look, .reply:
                title(
                    session.summary.isEmpty
                        ? String(localized: "Needs your input") : said[session.summary] ?? session.summary)
                if let bot = session.bot {
                    Text("Only OpenBot can take this answer.").font(.chat(TextSize.body)).foregroundStyle(.secondary)
                        .padding(.horizontal, Metrics.gapWide)
                    look(String(localized: "Open in OpenBot")) { PreviewLinks.openInOpenBot(bot) }
                } else {
                    look(String(localized: "Show Terminal")) { model.showTerminal(true) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var said: [String: String] { model.said }
    private func title(_ text: String) -> some View { AskTitle(text: text) }
    private func look(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, Metrics.gapWide)
    }

    private func note(_ index: Int, of labels: [String]) -> String {
        guard let notes = session.choiceNotes, notes.count == labels.count else { return "" }
        return notes[index]
    }

    /// The question, and what it names when nothing under it shows that whole.
    var asks: (title: String, detail: String?) {
        // One of the agent's own may begin like a permission. It says what its answers mean.
        guard session.questions == nil, session.choiceNotes == nil else {
            return (session.oneQuestion ?? session.summary, nil)
        }
        let asked = StripModel.permission(session.summary), own = !session.summary.hasPrefix("Allow ")
        if session.asksWhole != nil {
            return (own || asked.detail != nil ? asked.title : String(localized: "Allow this command?"), nil)
        }
        guard model.asking != nil else { return asked }
        // The change names its files, but none of its lines say that one is deleted.
        let deletes = session.summary.hasPrefix("Allow deleting ")
        // A question that names only the tool, or was read off the screen, has no file under it.
        return (
            own || asked.detail != nil ? asked.title : String(localized: "Allow editing?"), deletes ? asked.detail : nil
        )
    }

    /// What it asks about, whole: a command, or the lines an edit changes, and what else the agent says of it.
    @ViewBuilder private var asked: some View {
        if let whole = session.asksWhole {
            ScrollView {
                Text(verbatim: whole).font(.chatMono(TextSize.row)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Metrics.gapWide)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: model.most(part)).fixedSize(horizontal: false, vertical: true)
        }
        if let change = model.asking { AskedLines(model: model, change: change, part: part) }
        if let note = session.asksNote {
            Text(verbatim: said[note] ?? note).font(.chat(TextSize.body)).foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Metrics.gapWide)
        }
    }

    @ViewBuilder private var permission: some View {
        let asks = asks, routine = RoutineAsk(session.summary)
        title(said[asks.title] ?? asks.title)
        if session.asksWhole != nil || model.asking != nil {
            asked
        } else if let routine {
            RoutineAsked(ask: routine).padding(.horizontal, Metrics.gapWide)
        } else if let detail = asks.detail {
            // The buttons stand on a command's own line where they fit.
            ViewThatFits(in: .horizontal) {
                if !detail.contains(where: \.isNewline) {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.inset) {
                        command(detail)
                        Spacer(minLength: 0)
                        HStack(spacing: Metrics.gapWide) { buttons }
                    }
                }
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    command(detail)
                    answers
                }
            }
            .padding(.horizontal, Metrics.gapWide)
        }
        if let kept = StripModel.forSession(session) {
            Text("This Session allows \(kept) until this chat ends.").font(.chat(TextSize.caption))
                .foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
        if session.asksWhole != nil || model.asking != nil || routine != nil || asks.detail == nil {
            answers.padding(.horizontal, Metrics.gapWide)
        }
    }

    private func command(_ text: String) -> some View {
        Text(verbatim: text).font(.chatMono(TextSize.row)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The buttons on a line of their own.
    private var answers: some View { ButtonsRow { buttons }.frame(maxWidth: .infinity, alignment: .trailing) }

    @ViewBuilder private var buttons: some View {
        Button(StripModel.deny(session.summary)) { model.answer("deny") }.fixedSize()
        Group {
            if session.allowsForSession != nil {
                Button(String(localized: "This Session")) { model.answer("session") }
            }
            Button(StripModel.allow(session.summary)) { model.answer("allow") }.buttonStyle(.borderedProminent)
        }
        .fixedSize().disabled(!model.isArmed)
    }
}

/// A routine an agent asks for, whole: whose it is and when it runs, its prompt, and the command that will run without
/// asking.
struct RoutineAsked: View {
    let ask: RoutineAsk
    /// Whether it says the name, who runs it and when, which Agents Overview's row says itself.
    var named = true

    /// Said over the command, on every card.
    static func runs(_ ask: RoutineAsk) -> String {
        ask.hourly
            ? String(localized: "Starts only if this prints something. It runs every hour without asking:")
            : String(localized: "Starts only if this prints something. It runs each time without asking:")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if named {
                Text("\(Text(verbatim: ask.name)) \(Text(verbatim: "· " + ask.who).foregroundStyle(.secondary))")
                    .font(.chat(TextSize.body))
            }
            block(ask.prompt, .chat(TextSize.body))
            if let command = ask.command {
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    Text(verbatim: Self.runs(ask)).font(.chat(TextSize.caption)).foregroundStyle(.secondary)
                    block(command, .chatMono(TextSize.row))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private func block(_ text: String, _ font: Font) -> some View {
        Text(verbatim: text).font(font).padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
            .frame(maxWidth: .infinity, alignment: .leading).groupCard()
    }
}

/// What is asked, with the orange dot of a chat that waits for you.
struct AskTitle: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Circle().fill(Color(nsColor: .needsYou)).frame(width: Metrics.dotState, height: Metrics.dotState)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + Metrics.hairline }.accessibilityHidden(true)
            Text(verbatim: text).font(.chat(TextSize.heading, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(.horizontal, Metrics.gapWide)
    }
}

/// One answer: the digit that picks it, its words, and what it means. An answer the agent marks "(Recommended)"
/// says so at the row's end. With `ticked`, a box shows whether it is one of several picked.
struct AnswerRow: View {
    let key: String?, label: String, note: String
    /// Its words in the language the chat is read in, by what they are.
    var said: [String: String] = [:]
    let chosen: Bool
    var ticked: Bool?
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        let (words, recommended) = AskWords.split(label)
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Group {
                    if let ticked {
                        Image(systemName: ticked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(ticked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    } else {
                        Text(verbatim: key ?? "").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: Metrics.iconMenu, alignment: .leading)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    let words = Text(verbatim: said[words] ?? words)
                    if recommended {
                        WordsRow(gap: Metrics.lineGap, under: .leading) {
                            words
                        } end: {
                            Text("Recommended").font(.chat(TextSize.row)).foregroundStyle(.secondary).fixedSize()
                        }
                    } else {
                        words
                    }
                    if !note.isEmpty {
                        Text(verbatim: said[note] ?? note).font(.chat(TextSize.body)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.chat(TextSize.reading))
            .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapWide)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: chosen ? .fillSelected : hovering ? .fillHover : .clear),
                in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
            )
            .animation(.hover(hovering), value: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(ticked ?? chosen ? .isSelected : [])
    }
}

extension ChatModel {
    /// What its card is set up for. An agent may ask first and say what it offers a moment later (oh-my-pi), and ask
    /// the next in the same words (`id`).
    struct Card: Equatable { let question: String, questions: [SessionQuestion]?, choices: [String]?, id: String? }
    /// The card's words in the language the chat is read in, by what they were.
    var said: [String: String] { session.map(AskTold.of(app).said) ?? [:] }
    var card: Card? {
        asks == nil
            ? nil
            : session.map {
                Card(question: $0.summary, questions: $0.questions, choices: $0.choices, id: $0.questionId)
            }
    }
}
