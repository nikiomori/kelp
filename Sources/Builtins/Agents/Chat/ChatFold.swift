import Agents
import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the page shows from top to bottom: a turn, or the work of the agent after a message.
enum ChatItem: Equatable, Identifiable {
    case turn(SessionConversation.Turn), fold(ChatFold)
    var id: String {
        switch self {
        case .turn(let turn): turn.id
        case .fold(let fold): fold.id
        }
    }

    /// Its id in its part, which has one piece of work: that stays the same once it is over, and with it its pages.
    var inPart: String { if case .fold = self { "work" } else { id } }

    /// The turn it is, or nil for work.
    var turn: SessionConversation.Turn? { if case .turn(let turn) = self { turn } else { nil } }
    /// The first turn of it.
    var first: String { if case .fold(let fold) = self { fold.work.first?.id ?? id } else { id } }

    func has(_ turn: String) -> Bool { if case .fold(let fold) = self { fold.has(turn) } else { id == turn } }
    func holds(_ turn: String) -> Bool {
        if case .fold(let fold) = self { fold.hides(turn) } else { id == turn }
    }

    /// `turns` with the work before each answer that is over folded. What the user sent amid the work stays in sight,
    /// between the pieces of it. Of work that goes on, or was stopped before an answer, only what the tools did folds:
    /// what the agent says stays, and its tools are between its words while the fold is one of `open`. Work whose
    /// prompt isn't read yet stays as it is, as how long it took can't be told, and so does what goes on after
    /// an answer. While the agent `asks` to be allowed something, what nothing came of yet isn't done.
    static func all(
        _ turns: [SessionConversation.Turn], _ answers: [String: ChatAnswer], open: Set<String> = [],
        asks: Bool = false
    ) -> [ChatItem] {
        var items: [ChatItem] = [], work: [SessionConversation.Turn] = [], asked = false, answered = false
        func add(_ piece: [SessionConversation.Turn], _ fold: ChatFold) {
            guard piece.contains(where: { $0.role == .did && $0.note == nil }) else {
                items += piece.map(ChatItem.turn)
                return
            }
            if !fold.isAsked { items.append(.fold(fold)) }
            guard fold.isOpen else { return }
            items += piece.filter { open.contains(fold.id) || !fold.hides($0.id) }.map(ChatItem.turn)
        }
        func end(asks: Bool = false) {
            defer { work = [] }
            let answer = work.last.flatMap { answers[$0.id] }
            guard asked, answer != nil || !answered else {
                items += work.map(ChatItem.turn)
                return
            }
            var piece: [SessionConversation.Turn] = [], began = answer?.began ?? work.first?.at
            for turn in work {
                guard turn.role == .user || answer != nil && turn.id == work.last?.id else {
                    piece.append(turn)
                    continue
                }
                let until = turn.role == .user ? turn.at : answer?.ended
                add(
                    piece,
                    answer == nil
                        ? ChatFold(open: piece, asks: asks)
                        : .init(work: piece, began: began, ended: until, before: turn.id))
                items.append(.turn(turn))
                (piece, began) = ([], until)
            }
            add(piece, ChatFold(open: piece, asks: asks))
            answered = answer != nil
        }
        for turn in turns {
            if turn.role == .user, turn.amid != true {
                end()
                (asked, answered) = (true, false)
                items.append(.turn(turn))
            } else {
                work.append(turn)
                if answers[turn.id] != nil { end() }
            }
        }
        end(asks: asks)
        return items
    }
}

/// A message with the work and the words that follow it, or an answer the agent gave once woken with its own work.
struct ChatPart: Equatable, Identifiable {
    /// Its first item's, also where that isn't drawn.
    let id: String
    var items: [ChatItem] = []
    /// Where the first of them stands among all.
    let start: Int
    var fold: ChatFold? {
        items.lazy.compactMap { if case .fold(let fold) = $0 { fold } else { nil } }.first
    }

    /// The items from top to bottom, by their place in `items`. The line of work that goes on, where it stands between
    /// the words (`inLine`), comes under those said before it began, so it moves none of them, and under what the user
    /// allowed for it.
    func order(inLine: Bool) -> [Int] {
        var order = Array(items.indices)
        guard inLine, let fold, fold.isOpen, let line = items.firstIndex(where: { $0.id == fold.id }) else {
            return order
        }
        let said = Set(fold.work.prefix { $0.role == .agent || $0.note != nil }.map(\.id))
        let before = items[(line + 1)...].prefix { said.contains($0.id) }.count
        order.insert(order.remove(at: line), at: line + before)
        return order
    }

    /// The parts of what is drawn, which starts at `start`. The line of work that goes on stays where the start of it
    /// is cut off, as it tells of all of it.
    static func all(_ items: [ChatItem], from start: Int = 0) -> [ChatPart] {
        var parts: [ChatPart] = []
        for (index, item) in items.enumerated() {
            let begins =
                switch item {
                case .turn(let turn): turn.role == .user
                case .fold: parts.last.map { $0.fold != nil || $0.items.count > 1 } ?? true
                }
            if begins || parts.isEmpty { parts.append(ChatPart(id: item.id, start: index)) }
            parts[parts.count - 1].items.append(item)
        }
        guard let cut = parts.lastIndex(where: { $0.start <= start }) else { return parts }
        parts.removeSubrange(..<cut)
        let part = parts[0], line = part.fold.flatMap { $0.isOpen ? $0.id : nil }
        parts[0].items = part.items.enumerated()
            .filter { part.start + $0.offset >= start || $0.element.id == line }.map(\.element)
        return parts
    }
}

/// The work that led to an answer, or to a message the user sent amid it.
struct ChatFold: Equatable {
    let work: [SessionConversation.Turn], id: String, seconds: Double?
    /// It goes on, or was stopped before an answer.
    var isOpen = false
    /// The agent waits to be allowed the steps nothing came of yet.
    var asks = false
    init(open work: [SessionConversation.Turn], asks: Bool = false) {
        // Not by a note: what the user allows comes over work that is known already.
        self.init(work: work, began: nil, ended: nil, before: work.first { $0.note == nil }?.id ?? "")
        (isOpen, self.asks) = (true, asks)
    }
    init(work: [SessionConversation.Turn], began: Date?, ended: Date?, before turn: String) {
        self.work = work
        id = Self.id(of: turn)
        seconds = began.flatMap { ended?.timeIntervalSince($0) }
    }

    /// The line's id, by the turn it stands over.
    static func id(of turn: String) -> String { "work " + turn }

    func has(_ turn: String) -> Bool { work.contains { $0.id == turn } }
    /// Whether `turn` is out of sight while this is closed. Agents the work started, and pictures, stay in sight.
    func hides(_ turn: String) -> Bool {
        work.contains {
            $0.id == turn
                && (!isOpen
                    || $0.role == .did && $0.note == nil
                        && $0.steps?.contains { $0.helpers?.isEmpty == false || ($0.pictures ?? 0) > 0 } != true)
        }
    }

    /// "Worked for 2 min 14 s", or what was done where the time isn't known.
    var title: String {
        if let seconds { return String(localized: "Worked for \(ChatAnswer.took(seconds))") }
        return words.isEmpty ? String(localized: "Worked") : words
    }

    private var steps: [SessionConversation.Step] { work.flatMap { $0.role == .did ? $0.steps ?? [] : [] } }
    /// The steps without those that wait to be allowed. An agent that was started works.
    private var done: [SessionConversation.Step] {
        steps.filter { !asks || $0.waits != true || $0.helpers?.isEmpty == false }
    }
    /// Its first step is asked for on the card, and there is nothing to tell of it yet.
    var isAsked: Bool { !steps.isEmpty && done.isEmpty }
    private static let reads: Set = ["read"]
    private static let runs: Set = ["bash", "shell", "shell_command", "exec_command", "local_shell"]

    /// What it took: the files read, the commands run, and any other steps when there were neither.
    var words: String {
        let read = Set(done.filter { Self.reads.contains($0.tool.lowercased()) }.map(\.detail)).count
        let ran = done.count { Self.runs.contains($0.tool.lowercased()) }
        let parts = [
            read > 0 ? String(localized: "\(read) files read") : nil,
            ran > 0 ? String(localized: "\(ran) commands") : nil,
            read + ran == 0 && !done.isEmpty ? String(localized: "\(done.count) steps") : nil
        ]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
    /// The plans finished in it.
    var plans: [[ChatAims.Phase]] { work.compactMap(\.plan) }
    /// The agents it started.
    var helpers: [SessionConversation.Helper] { steps.flatMap { $0.helpers ?? [] } }
    /// What went wrong. What the user said no to didn't.
    var failed: Int { steps.count { $0.failed == true && $0.notRun == nil } }

    /// The files and pages of all its runs, each once, as one run that did it all.
    var made: SessionConversation.Turn {
        var files: [SessionTurn.Turn.File] = [], pages: [SessionConversation.Page] = []
        for file in work.flatMap({ $0.files ?? [] }) {
            if let index = files.firstIndex(where: { $0.path == file.path }) {
                files[index].added += file.added
                files[index].removed += file.removed
            } else {
                files.append(file)
            }
        }
        for page in work.flatMap({ $0.pages ?? [] }) {
            pages.removeAll { $0.item.target == page.item.target }
            pages.append(page)
        }
        return .init(id: id, role: .did, text: "", at: work.first?.at, files: files, pages: pages)
    }
}

extension ChatModel {
    /// Why the turn stopped, when an error ended it. A plan limit is said by the pane's strip.
    var stopped: String? {
        guard let session, session.status == .error, session.limitHit == nil, sent.isEmpty else { return nil }
        let failed = turns.last { $0.role == .user || $0.note?.kind == .requestFailed }?.note?.text
        return failed ?? (session.summary.isEmpty ? String(localized: "An error ended the turn.") : session.summary)
    }
    /// What the agent said as it ended with an error, empty when it said nothing. nil for one that didn't fail.
    var ended: String? {
        guard let session, session.endedWithError, !session.connectionLost, let code = session.exitCode else {
            return nil
        }
        return code < 128 && session.summary != ExitReason.unsaid(code) ? session.summary : ""
    }
    /// The turns without the agent's own words for the error, which would say it twice.
    func turns(without error: String) -> [Turn] {
        if turns.last?.note?.kind == .requestFailed { return turns.dropLast() }
        guard var last = turns.last, last.role == .agent, last.text.hasSuffix(error) else { return turns }
        last.text = last.text.dropLast(error.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return turns.dropLast() + (last.text.isEmpty ? [] : [last])
    }
}

/// Why the turn stopped or the agent ended, when an error did it, with the button that helps. A plan limit has the
/// pane's own strip.
struct ChatStopped: View {
    let model: ChatModel, reason: String, session: Session

    var body: some View {
        let way = model.wayOn(after: reason)
        WordsRow {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: way == nil ? reason : model.grownTooLong)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let way {
                    Text(verbatim: way.about).font(.chat(TextSize.caption)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let next = LimitStop.rowLine(session) {
                    Text(verbatim: next.word + " " + next.text).font(.chat(TextSize.caption)).foregroundStyle(
                        .secondary)
                }
            }
        } end: {
            if session.status == .exited {   // the bar under the chat has Restart
                Button(String(localized: "Show Terminal")) { model.showTerminal(true) }.fixedSize()
            } else if session.agent == Session.claudeAgent, Self.wantsLogin(reason) {
                Button(String(localized: "Sign In in Terminal")) { Task { await model.send("/login") } }.fixedSize()
            } else if let way {
                Button(way.title) { Task { await model.goOn(way) } }.buttonStyle(.borderedProminent)
                    .fixedSize().disabled(model.goesOn)
            } else if !model.neverSent {   // the message held over the field has Send Now
                Button(String(localized: "Try Again")) { Task { await model.send("continue") } }.fixedSize()
            }
        }
        .font(.chat(TextSize.body)).padding(Metrics.inset)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }

    nonisolated static func wantsLogin(_ reason: String) -> Bool {
        ["/login", "log in", "logged in", "authenticat", "oauth"].contains { reason.lowercased().contains($0) }
    }
}
