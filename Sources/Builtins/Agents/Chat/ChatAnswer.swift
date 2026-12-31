import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The end of what the agent answered to one prompt: when it came, how long it took, and where the turn lies between
/// the others.
struct ChatAnswer: Equatable {
    /// `began` is nil for one the agent gave once woken, with no prompt since the answer before it.
    var ended: Date, began: Date?
    /// When the turn before was over, however it ended.
    var after: Date?
    /// It is the chat's last, so its actions always show.
    var last = false
    /// The agent was woken after it and went on, so the prompt's turn doesn't end here.
    var goesOn = false
    /// How long it took is said over it (`ChatFold.title`).
    var untimed = false
    func timed(_ on: Bool) -> ChatAnswer {
        var answer = self
        answer.untimed = !on
        return answer
    }

    /// The answers by the id of the turn each ends with. What the agent still works on hasn't ended, unless it said so
    /// itself: then only its background work goes on.
    static func all(_ turns: [SessionConversation.Turn], working: Bool) -> [String: ChatAnswer] {
        var answers: [String: ChatAnswer] = [:], prompt: Date?, before: Date?, open: (String, ChatAnswer)?
        var given: String?, stopped: Date?   // the last answer to this prompt so far, and when the agent was stopped
        var seen: Date?, asked: Date?   // the last sign of the turn so far, and when its message was sent
        func close() {
            guard let (id, answer) = open else { return }
            if let given { answers[given]?.goesOn = true }
            answers[id] = answer
            (given, prompt, open) = (id, nil, nil)
        }
        for turn in turns {
            // Words it was stopped in are its answer once it goes on by itself.
            if turn.role != .user, turn.note == nil, stopped != nil, open?.1.ended == stopped { close() }
            switch turn.role {
            case .user where turn.amid == true: break
            case .user:
                close()
                before = Self.ended(seen, asked: asked, next: turn.at) ?? before
                (given, stopped, prompt, asked) = (nil, nil, turn.at, turn.at)
            case .agent where turn.printed != nil: close()   // a command's, not the agent's
            case .agent:
                if let ended = turn.ended { open = (turn.id, .init(ended: ended, began: prompt, after: before)) }
                if turn.over == true { close() }
            case .did where turn.note != nil: break   // it may come after the last words
            case .did:
                open = nil   // it went on after those words
                if let given { answers[given]?.goesOn = true }
            }
            if turn.over == false { stopped = turn.ended ?? turn.at }
            // What Kelp notes of the next turn as it begins may stand before its message.
            if turn.note == nil { seen = [seen, turn.at, turn.ended].compactMap(\.self).max() }
        }
        if !working { close() }
        if let last = turns.last(where: { $0.note == nil })?.id { answers[last]?.last = true }
        return answers
    }

    /// When a turn was over by the time the `next` message was sent. One whose request failed, or whose agent was
    /// killed, has no end of its own: that is its last sign. It may have left none but its message, and its snapshot is
    /// dated a moment before or after that, as the next one's is: what lies between belongs to the nearer.
    /// nil when both were sent at once, and are one turn.
    private static func ended(_ seen: Date?, asked: Date?, next: Date?) -> Date? {
        guard let seen, let asked, let next else { return seen }
        let apart = next.timeIntervalSince(asked)
        return seen == asked && apart < 2 ? nil : max(seen, asked + apart / 2)
    }

    /// Whether something that happened at `at` belongs to this turn.
    func holds(_ at: Date) -> Bool { at <= ended && at > after ?? .distantPast }

    /// The turn of `kept` (newest first) that its Undo takes back: the one that began with the user's message, and with
    /// it what the agent did once woken since. nil when nothing changed, or Kelp has no copy from before it.
    func undoes(_ kept: [SessionTurns.Mark]) -> SessionTurns.Mark? {
        let own = kept.filter { holds($0.at) }
        // When all that are kept are its own, the first may be gone already.
        guard let first = own.last, own.count < SessionTurns.most else { return nil }
        return own.first?.endTree != first.tree || own.contains { $0.databases != false } ? first : nil
    }

    /// When it came, and how long it took.
    var words: [String] {
        let time = ended.formatted(date: .omitted, time: .shortened)
        guard !untimed, let began, ended > began else { return [time] }
        return [time, Self.took(ended.timeIntervalSince(began))]
    }
    static func took(_ seconds: Double) -> String {
        Duration.seconds(max(1, seconds.rounded())).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }
    /// In whole minutes that are over.
    static func minutes(_ seconds: Double) -> String {
        Duration.seconds(60 * (seconds.rounded() / 60).rounded(.down)).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// Under an answer: when it came, then copy it, read it in another language, go on from it in another chat, put the
/// files back as they were before it.
struct ChatActs: View {
    let text: String, answer: ChatAnswer, model: ChatModel
    /// Set when it can be translated: whether it is, and what the button does.
    var translate: (on: Bool, toggle: () -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            // In a narrow chat the buttons stay, and how long it took goes before when it came.
            ViewThatFits(in: .horizontal) {
                said(answer.words)
                said([answer.words[0]])
                Color.clear.frame(width: 0, height: 0)
            }
            HStack(spacing: Metrics.iconGap) { icons }.control(of: model)
        }
    }

    private func said(_ words: [String]) -> some View {
        HStack(spacing: Metrics.inset) { ForEach(words, id: \.self) { Text(verbatim: $0) } }
            .font(.chat(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
            .padding(.trailing, Metrics.gapWide)
    }

    @ViewBuilder private var icons: some View {
        act("doc.on.doc", String(localized: "Copy Answer")) { copyText(text) }
        if let translate {
            Button(action: translate.toggle) { Image(systemName: "translate") }
                .buttonStyle(IconButtonStyle(String(localized: "Translate"), size: .row, isOn: translate.on))
        }
        ForEach(model.ways(from: answer), id: \.title) { way in
            act(way.symbol, way.title) { Task { await way.go() } }
        }
    }

    private func act(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }.buttonStyle(IconButtonStyle(name, size: .row))
    }
}

extension ChatModel {
    /// Whether an answer can be forked and its turn undone. Agents Overview's chat changes no files, and a copy of it
    /// would be no Overview. A bot's chat is OpenBot's.
    var canGoBack: Bool { session?.role != .overview && !isBot }

    typealias Way = (symbol: String, title: String, go: @MainActor () async -> Void)
    /// Where the chat can go from `answer`: the buttons under it, and rows of its menu.
    func ways(from answer: ChatAnswer) -> [Way] {
        guard canGoBack, !answer.goesOn else { return [] }
        var ways: [Way] = []
        if AgentActions(app).canFork(id) {
            let title = String(localized: "Fork After This Answer")
            ways.append(("arrow.triangle.branch", title, { await self.fork(after: answer) }))
        }
        if let turn = answer.undoes(turnsKept), turn.undone == nil {
            ways.append(("arrow.uturn.backward", String(localized: "Undo Turn…"), { await self.undo(turn) }))
        }
        return ways
    }

    /// Goes on from `answer` in a new chat beside this one; from the last, with a plain copy.
    func fork(after answer: ChatAnswer) async {
        let actions = AgentActions(app)
        if answer.last { return actions.fork(id) }
        guard let points = await app.call(SessionForkPoints(id: id)) else { return }
        guard let point = points.first(where: { $0.at.map(answer.holds) == true }) else {   // newest first
            return Banner.show(String(localized: "The chat can’t be forked after this answer any more."))
        }
        actions.fork(id, after: point.id)
    }

    /// Whether the files that this work changed were put back since, here or from a diff: its turn is the last that
    /// began before it.
    func isPutBack(_ fold: ChatFold) -> Bool {
        guard let at = fold.work.last(where: { $0.role == .did && $0.at != nil })?.at else { return false }
        return turnsKept.first { $0.at <= at }?.undone != nil
    }

    /// Reads the turns that can be undone.
    func readTurns() async {
        guard canGoBack, let kept = await app.quiet(SessionTurns(id: id)), !Task.isCancelled else { return }
        turnsKept = kept
    }

    /// Undoes `turn`, after asking.
    func undo(_ turn: SessionTurns.Mark) async {
        if let came = await TurnUndo.ask(turn, in: app), !came.undone { Banner.show(came.words) }
    }
}

/// The agent's thinking before a step or an answer, closed.
struct ChatThought: View {
    let thought: SessionConversation.Thought, model: ChatModel
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                model.unfolds { open.toggle() }
            } label: {
                HStack(spacing: Metrics.gap) {
                    Text("Thought for \(ChatAnswer.took(thought.seconds))")
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.chat(TextSize.row)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open {
                ChatSaid(thought.text, model).font(.chat(TextSize.row)).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Metrics.inset)
            }
        }
    }
}
