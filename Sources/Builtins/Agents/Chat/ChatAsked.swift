import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The change an agent asks to make, read from its call, so it is seen before it is allowed.
struct AskedChange: Equatable {
    /// The call, and the file it edits, from the chat's folder.
    let step: String, path: String
    let lines: [ChatDiff.Line]
    /// Show All was clicked.
    var whole = false
    /// The most lines shown before that.
    static let few = 8

    var added: Int { lines.count { $0.line.kind == .add } }
    var removed: Int { lines.count { $0.line.kind == .del } }

    /// The call's lines, each with its "+", "-" or " ", and "..." where some were left out.
    static func lines(_ lines: [String]) -> [ChatDiff.Line] {
        var skips = false
        return lines.compactMap { line in
            if line == "..." {
                skips = true
                return nil
            }
            defer { skips = false }
            let kind: DiffLine.Kind = line.hasPrefix("+") ? .add : line.hasPrefix("-") ? .del : .context
            return .init(line: DiffLine(kind: kind, text: String(line.dropFirst())), skips: skips)
        }
    }

    /// Whether `step` changes files.
    static func isEdit(_ step: SessionConversation.Step) -> Bool { edits.contains(step.tool.lowercased()) }
    private static let edits = ["edit", "write", "multiedit", "apply_patch", "applypatch", "create", "write_file"]

    /// The edit among `steps` that `question` asks to allow. One that names its files is matched by them. One that
    /// names only some, the tool, or nothing (read off the agent's screen) is about the one call that waits.
    static func step(
        asked question: String, in steps: [SessionConversation.Step], path: (String) -> String
    ) -> SessionConversation.Step? {
        let waiting = steps.filter { $0.waits == true }
        let verbs = ["deleting", "editing", "writing"]
        let what = question.hasPrefix("Allow ") ? question.dropFirst(6).dropLast() : nil
        let kind = what.map { $0.prefix { $0 != " " }.lowercased() }
        // A Codex patch's: "deleting b.swift, editing a.swift, c.swift".
        func files(_ names: some StringProtocol) -> Set<String> {
            let names = String(names).replacing(/\b(deleting|editing|writing)\ /, with: "")
            return Set(names.components(separatedBy: ", ").map { path(($0 as NSString).expandingTildeInPath) })
        }
        let found =
            if let what, let kind, verbs.contains(kind), !what.hasSuffix("…") {
                waiting.first { files($0.detail) == files(what) }
            } else if waiting.count == 1, kind.map((edits + verbs).contains) ?? true {
                waiting.first
            } else {
                nil as SessionConversation.Step?
            }
        return found.flatMap { isEdit($0) ? $0 : nil }
    }
}

extension ChatModel {
    /// Whether the agent asks something before it starts, or before it does what a command says, so what is sent waits.
    /// One that quit there left nothing newer to read, and asks no more. A plan from before it was started again takes
    /// words at once.
    var waitsToStart: Bool { conversation?.asksFirst == true && session?.status != .exited && !asksPlan }
    private var asksPlan: Bool { session?.summary == PlanAsk.question }
    /// The same before the start, with answers only its terminal has. The row of one just answered has none either, a
    /// moment before the conversation is read again.
    var asksFirst: Bool {
        waitsToStart && turns.isEmpty && session?.choices == nil
            && (session?.status == .waiting || session?.statusAt == readAt)
    }

    /// Whether a call of the agent's waits for the answer. None does for a dialog the user opened (/config): what is
    /// sent is a message there, which waits until that is closed.
    /// Limit: one that is opened while a command runs (Crush's sessions) counts as asked by that.
    private var asksByCall: Bool {
        guard let last = turns.last(where: { $0.note == nil }), last.over == nil else { return false }
        return last.steps?.contains { $0.waits == true } == true
    }

    /// What the empty field says: what words do while the agent asks something, and else that they are a message.
    var fieldSays: String {
        if let says = voice.fieldSays(self) { return says }
        let message =
            session?.role == .overview
            ? String(localized: "Write to the manager")
            : beginning != nil
                ? String(localized: "What should \(app.catalog.name(session?.agent)) do?")
                : String(localized: "Message \(app.catalog.name(session?.agent))")
        return switch asks {
        case .permission? where asksPlan, .choices? where asksPlan: String(localized: "Or say what to change")
        case .choices? where waitsToStart, .look? where waitsToStart: message   // it waits for the answer
        case .choices? where session?.asksPermission == true || session?.asksWhole != nil, .permission?:
            String(localized: "Or tell it what to do instead")
        // Only its terminal, or OpenBot, takes the answer, or the user opened it.
        case .look? where sheet == nil && (isBot || session?.questionId == ""): message
        case .look? where sheet == nil && session?.choices == nil && !asksByCall: message
        case .look? where sheet?.question.options.isEmpty == true || session?.choices == []:
            String(localized: "Your answer")
        case .choices?, .look?: String(localized: "Or type another answer")
        case .reply?, nil: message
        }
    }

    /// Goes on to the next question, or sends all the answers after the last.
    func nextQuestion() {
        guard let sheet, isArmed, sheet.isAnswered else { return }
        guard sheet.isLast, let answers = sheet.answers else { return self.sheet?.forward() ?? () }
        Task {
            // No hook waits for them any more: the terminal has the dialog.
            if await app.call(SessionAnswer(id: id, answers: answers)) != true { showTerminal(false) }
        }
    }

    /// The edit the agent waits to be allowed. nil for anything else it asks, and for an agent that writes a call down
    /// only once it is allowed.
    var wanted: SessionConversation.Step? {
        guard let session, asks == .permission || session.asksPermission, let steps = last?.steps
        else { return nil }
        return AskedChange.step(asked: session.summary, in: steps, path: fullPath)
    }

    /// One part in so many of the chat's height, in whole points: `ViewThatFits` takes a card a fraction of a point
    /// higher than it is drawn for one that doesn't fit.
    func most(_ part: CGFloat) -> CGFloat { (height / part).rounded(.down) }

    /// The change on the card.
    var asking: AskedChange? { change.flatMap { $0.step == wanted?.id ? $0 : nil } }
    /// The edit whose lines are read: that one, or one that waits and isn't asked about yet. Its card comes with them.
    var awaited: SessionConversation.Step? {
        wanted ?? last?.steps?.first { $0.waits == true && AskedChange.isEdit($0) }
    }

    func readChange() async {
        guard let edit = awaited, let step = edit.id, change?.step != step else { return }
        let lines = (await app.quiet(SessionStepResult(id: id, step: step)) ?? nil)?.lines ?? []
        guard !lines.isEmpty, !Task.isCancelled else { return }
        change = AskedChange(
            step: step, path: ChatSteps.detail(edit.detail, in: session?.cwd), lines: AskedChange.lines(lines))
    }

    /// The line of a run of tools: what it did, and what it waits to be allowed. What a command brought up is about
    /// none of them. A command that still runs isn't said to have run: it isn't counted, and one alone is only named,
    /// as in the line of a piece of work.
    func line(of turn: Turn) -> String {
        let isLast = turn.id == last?.id
        let asks = isLast && session?.status == .waiting && !waitsToStart && turn.asking != nil
        if isLast, working, let deeds = turn.askingDeeds, deeds.contains(where: { $0.kind == .wantsRun }) {
            let done = deeds.filter { ![.wants, .wantsRun].contains($0.kind) }
            return done.isEmpty ? ChatFold(open: [turn]).title : ChatDeed.line(done)
        }
        // A chat that another version of Kelp's daemon read has the English words alone.
        return (asks ? turn.askingDeeds : turn.deeds).map(ChatDeed.line) ?? (asks ? turn.asking : nil) ?? turn.text
    }
}

/// The file an agent asks to edit, how much changes in it, and the lines.
struct AskedLines: View {
    let model: ChatModel, change: AskedChange
    var part: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text(verbatim: change.path).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ChatCounts(added: change.added, removed: change.removed)
            }
            .font(.chatMono(TextSize.row))
            VStack(alignment: .leading, spacing: 0) {
                // The buttons under it stay in sight, however much changes.
                ScrollView {
                    ChatDiffLines(
                        lines: change.whole ? change.lines : Array(change.lines.prefix(few)), path: change.path,
                        inset: Metrics.gapWide)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: model.most(part)).fixedSize(horizontal: false, vertical: true)
                if !change.whole, change.lines.count > few {
                    Button(String(localized: "Show All (\(change.lines.count) lines)")) { model.change?.whole = true }
                        .buttonStyle(PointerButtonStyle(flush: true)).font(.chat(TextSize.row))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
                }
            }
            .background(Color(nsColor: model.app.themes.terminalBackground))
            .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
        }
        .padding(.horizontal, Metrics.gapWide)
    }
    private var few: Int { AskedChange.few }
}
