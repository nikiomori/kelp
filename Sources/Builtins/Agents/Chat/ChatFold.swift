import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the page shows from top to bottom: a turn, or the work of a finished one as a line.
enum ChatItem: Equatable, Identifiable {
    case turn(SessionConversation.Turn), fold(ChatFold)
    var id: String {
        switch self {
        case .turn(let turn): turn.id
        case .fold(let fold): fold.id
        }
    }

    func holds(_ turn: String) -> Bool {
        if case .fold(let fold) = self { fold.work.contains { $0.id == turn } } else { id == turn }
    }

    /// `turns` with the work before each answer that is over folded. One stopped before an answer stays as it is, and
    /// so does one whose prompt isn't read yet: how long it took can't be told. What the user sent amid the work stays
    /// in sight, between the pieces of it.
    static func all(_ turns: [SessionConversation.Turn], _ answers: [String: ChatAnswer]) -> [ChatItem] {
        var items: [ChatItem] = [], work: [SessionConversation.Turn] = [], asked = false
        func end() {
            defer { work = [] }
            guard asked, let last = work.last, let answer = answers[last.id] else {
                items += work.map(ChatItem.turn)
                return
            }
            var piece: [SessionConversation.Turn] = [], began = answer.began ?? work.first?.at
            for turn in work {
                guard turn.role == .user || turn.id == last.id else {
                    piece.append(turn)
                    continue
                }
                let until = turn.role == .user ? turn.at : answer.ended
                if piece.contains(where: { $0.role == .did && $0.note == nil }) {
                    items.append(.fold(ChatFold(work: piece, began: began, ended: until, before: turn.id)))
                } else {
                    items += piece.map(ChatItem.turn)
                }
                items.append(.turn(turn))
                (piece, began) = ([], until)
            }
        }
        for turn in turns {
            if turn.role == .user, turn.amid != true {
                end()
                asked = true
                items.append(.turn(turn))
            } else {
                work.append(turn)
                if answers[turn.id] != nil { end() }
            }
        }
        end()
        return items
    }
}

/// The work that led to an answer, or to a message the user sent amid it.
struct ChatFold: Equatable {
    let work: [SessionConversation.Turn], id: String, seconds: Double?
    init(work: [SessionConversation.Turn], began: Date?, ended: Date?, before turn: String) {
        self.work = work
        id = Self.id(of: turn)
        seconds = began.flatMap { ended?.timeIntervalSince($0) }
    }

    /// The line's id, by the turn it stands over.
    static func id(of turn: String) -> String { "work " + turn }

    private var steps: [SessionConversation.Step] { work.flatMap { $0.role == .did ? $0.steps ?? [] : [] } }
    private static let reads: Set = ["read"]
    private static let runs: Set = ["bash", "shell", "shell_command", "exec_command", "local_shell"]

    /// What it took: the files read, the commands run, and any other steps when there were neither.
    var words: String {
        let read = Set(steps.filter { Self.reads.contains($0.tool.lowercased()) }.map(\.detail)).count
        let ran = steps.count { Self.runs.contains($0.tool.lowercased()) }
        let parts = [
            read > 0 ? String(localized: "\(read) files read") : nil,
            ran > 0 ? String(localized: "\(ran) commands") : nil,
            read + ran == 0 && !steps.isEmpty ? String(localized: "\(steps.count) steps") : nil
        ]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
    /// The agents it started.
    var helpers: [SessionConversation.Helper] { steps.flatMap { $0.helpers ?? [] } }
    var failed: Int { steps.count { $0.failed == true } }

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

/// "Worked for 2 min 14 s", which opens into all that was said and done on the way to the answer. Closed, what it made
/// is under it.
struct ChatFoldView: View {
    let fold: ChatFold, model: ChatModel, code: NSColor
    var needle = ""
    private var open: Bool { model.unfolded.contains(fold.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.chatGap) {
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                Button {
                    model.holds = true
                    if open { model.unfolded.remove(fold.id) } else { model.unfolded.insert(fold.id) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                        Text(worked).fontWeight(.medium).fixedSize()
                        Text(took).foregroundStyle(.secondary).lineLimit(1)
                        Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .font(.ui(TextSize.body))
                }
                .buttonStyle(PointerButtonStyle(flush: true))
                .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
                Divider()
            }
            if open {
                ForEach(fold.work) {
                    TurnView(turn: $0, model: model, code: code, needle: needle).equatable().id($0.id)
                }
            } else {
                if !fold.helpers.isEmpty { ChatAgents(helpers: fold.helpers, model: model, folded: true) }
                ChatMade(turn: fold.made, model: model, page: nil)
            }
        }
    }

    private var worked: String {
        fold.seconds.map { String(localized: "Worked for \(ChatAnswer.took($0))") } ?? String(localized: "Worked")
    }
    private var took: AttributedString {
        var words = AttributedString(fold.words)
        if fold.failed > 0 {
            var failed = AttributedString(String(localized: "\(fold.failed) failed"))
            failed.foregroundColor = .textRed
            words += AttributedString(fold.words.isEmpty ? "" : ", ") + failed
        }
        return words
    }
}

/// Why the turn stopped, when an error ended it, with the button that helps. A plan limit has the pane's own strip.
struct ChatStopped: View {
    let model: ChatModel, reason: String, session: Session

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: reason).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let next = LimitStop.rowLine(session) {
                    Text(verbatim: next.word + " " + next.text).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if session.agent == Session.claudeAgent, Self.wantsLogin(reason) {
                Button(String(localized: "Sign In in Terminal")) { Task { await model.send("/login") } }.fixedSize()
            } else if !model.neverSent {   // the message held over the field has Send Now
                Button(String(localized: "Try Again")) { Task { await model.send("continue") } }.fixedSize()
            }
        }
        .font(.ui(TextSize.body)).padding(Metrics.inset)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }

    nonisolated static func wantsLogin(_ reason: String) -> Bool {
        ["/login", "log in", "logged in", "authenticat", "oauth"].contains { reason.lowercased().contains($0) }
    }
}
