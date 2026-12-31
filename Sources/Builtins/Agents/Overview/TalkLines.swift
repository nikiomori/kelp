import Core
import Foundation
import KelpKit

/// One message of a conversation on the page.
struct TalkLine: Identifiable, Equatable {
    enum Who: Hashable { case user, manager, agent(String) }
    var id: String, who: Who
    /// The chat it was said in.
    var chat: String?
    /// In a goal's conversation the task its agent is at, by its id.
    var task: String?
    /// The agent that the manager's words are for.
    var to: String?
    /// Markdown when an agent wrote them.
    var words: String
    var files: [String] = [], at: Date?
    /// Those that came with it and that only its chat has.
    var pictures: [ChatPicture] = []
    /// How the work looks, for the message it came with.
    var proof: TreeProof?
    /// The goals and tasks that the manager made of what was said before this, by their trees' ids.
    var made: [String] = []
}

/// What was said to an agent, and the last it said back before the next message. What it did in between stays in its
/// chat.
struct TalkRound: Equatable {
    let asked: SessionConversation.Turn?, what: TalkAsked?
    var said: SessionConversation.Turn?
    /// When the next message came.
    var next: Date?

    init(asked: SessionConversation.Turn? = nil, said: SessionConversation.Turn? = nil) {
        (self.asked, self.said, what) = (asked, said, asked.map(TalkAsked.init))
    }

    /// Whether the user said it, and neither Kelp nor the manager.
    var isUsers: Bool {
        switch what {
        case .user, .about, .answer: true
        default: false
        }
    }
    func holds(_ time: Date) -> Bool { (asked?.at ?? .distantPast) <= time && time < next ?? .distantFuture }

    static func all(_ turns: [SessionConversation.Turn]) -> [TalkRound] {
        turns.reduce(into: []) { rounds, turn in
            let last = rounds.count - 1
            switch turn.role {
            case .user,
                .did where [.message, .answered].contains(turn.note?.kind):
                if last >= 0 { rounds[last].next = turn.at }
                rounds.append(TalkRound(asked: turn))
            case .agent where turn.printed == nil && !turn.text.allSatisfy(\.isWhitespace):
                if last < 0 { rounds.append(TalkRound(said: turn)) } else { rounds[last].said = turn }
            default: break
            }
        }
    }
}

/// What a message to an agent was: the user's own words, or what Kelp or the manager told it.
enum TalkAsked: Equatable {
    case user(Said)
    /// The user's words about a goal, by the first letters of its id.
    case about(TreeAbout, tree: String, Said)
    /// Their answer to a question the agent asked with a tool of its own.
    case answer(to: String, Said)
    /// News that Kelp gave it, of a goal or of a chat, by the first letters of its id.
    case news(from: String?)
    case brief, told(TaskTold)
    /// Kelp had it go on after it was cut off.
    case goOn

    init(_ turn: SessionConversation.Turn) {
        let sent = SentPictures(turn.text), words = sent.files.isEmpty ? turn.words : sent.words
        if let note = turn.note, note.kind == .answered {
            self = .answer(to: note.text ?? "", Said(words: note.answer ?? ""))
        } else if let note = turn.note {
            self = .news(from: note.fromId)
        } else if let told = TaskTold(words) {
            self = .told(told)
        } else if TaskBrief.parts(turn.text).told != nil {
            self = .brief
        } else if let (words, about, tree) = TreeAbout.read(words) {
            let words = words == TreeAbout.onlyPicture ? "" : words
            self = .about(about, tree: tree, Said(words: words, files: sent.files))
        } else if words == Session.goOnText {
            self = .goOn
        } else {
            self = .user(Said(words: words, files: sent.files))
        }
    }

    /// The goal it is about, by the first letters of its id.
    var tree: String? {
        switch self {
        case .about(_, let tree, _): tree
        case .news(let from): from
        default: nil
        }
    }
}

/// The conversations of the page, put together of what each agent's own chat and the goals keep: the words as they
/// were said, and nothing of what was done in between.
@MainActor
struct Talk {
    let app: AppModel
    let reader: TalkReader

    /// Everything said to the manager and by it, with the tasks it made.
    func manager() -> [TalkLine] {
        let rounds = app.workbench.overviewChat.map(rounds) ?? [], manager = app.workbench.overviewChat?.id
        let begun = Dictionary(grouping: app.trees.filter(\.isStarted)) { Self.began($0, in: rounds) }
        return rounds.enumerated().flatMap { at, round -> [TalkLine] in
            let made = begun[at, default: []].map(\.id)
            var answer = said(round, .manager, "\(at)", in: manager)
            if !made.isEmpty {
                answer = answer ?? TalkLine(id: "\(at) made", who: .manager, words: "", at: round.asked?.at)
                answer?.made = made.reversed()
            }
            return asked(round, "\(at)", .manager, in: manager) + [answer].compactMap(\.self)
        }
    }

    /// A goal: what the user wrote, and what the manager and each of its agents said since.
    func goal(_ tree: TaskTree) -> [TalkLine] {
        let short = String(tree.id.prefix(8)), manager = app.workbench.overviewChat?.id
        var lines: [TalkLine] = [], heard = false, isIts = false
        let rounds = app.workbench.overviewChat.map(rounds) ?? [], began = Self.began(tree, in: rounds)
        for (at, round) in rounds.enumerated() {
            // The answer to a question of its own goes on with what it was at.
            if case .answer? = round.what, at != began {} else { isIts = round.what?.tree == short || at == began }
            guard isIts else { continue }
            if case .about(.answer(let question, _), _, _)? = round.what {
                lines.append(TalkLine(id: "\(at) asks", who: .manager, words: question, at: round.asked?.at))
            }
            switch round.what {
            case .about(.answer, _, _)?, .about(.tree, _, _)?, .answer?:   // the goal keeps the user's other words
                lines += asked(round, "\(at)", .manager, in: manager)
            default: break
            }
            if let line = said(round, .manager, "\(at)", in: manager) {
                lines.append(line)
                heard = true
            }
        }
        for task in tree.tasks where task.state != .dropped { lines += self.lines(task, tree, inGoal: heard) }
        if !heard, let told = tree.told {
            lines.append(TalkLine(id: "told", who: .manager, words: told, at: tree.changed))
        }
        return Self.sorted([wrote(tree, but: lines)] + lines)
    }

    /// A task: what the user wrote, what the manager told its agent, and what that said. The draft that the user is
    /// asked about (`but`) isn't among it.
    func task(_ task: TreeTask, _ tree: TaskTree, but draft: Int? = nil) -> [TalkLine] {
        var task = task
        task.drafts?.removeAll { $0.number == draft }
        let agent = task.agent(in: app), chat = app.chat(of: task)
        let began = chat.flatMap { reader.hasEarlier($0.id, app) ? nil : rounds($0).first?.asked?.at }
        let brief = TalkLine(
            id: "brief", who: .manager, to: agent, words: task.words,
            at: began ?? chat?.createdAt)
        let lines =
            [brief]
            + lines(task, tree, inGoal: nil).map { line in
                var line = line
                line.task = nil
                return line
            }
        return Self.sorted([wrote(tree, but: lines)] + lines)
    }

    /// A chat that is at no task.
    func chat(_ chat: Session) -> [TalkLine] {
        rounds(chat).enumerated().flatMap { at, round -> [TalkLine] in
            let who = TalkLine.Who.agent(chat.agent ?? "")
            return asked(round, "\(at)", who, in: chat.id) + [said(round, who, "\(at)", in: chat.id)].compactMap(\.self)
        }
    }

    // MARK: Parts

    /// Where the manager was given `tree`: by a message about it, or else by the one it made the tree of.
    private static func began(_ tree: TaskTree, in rounds: [TalkRound]) -> Int? {
        let short = String(tree.id.prefix(8))
        return rounds.firstIndex { round in
            if case .about(.goal, short, _)? = round.what { true } else { false }
        } ?? rounds.firstIndex { $0.asked != nil && $0.holds(tree.made) }
    }

    /// What the user wrote for the goal. The pictures that came with something they said since stand with that.
    private func wrote(_ tree: TaskTree, but lines: [TalkLine]) -> TalkLine {
        let since = Set(lines.flatMap(\.files)), later = lines.reduce(0) { $0 + $1.pictures.count }
        let files = (tree.files ?? []).filter { !since.contains($0) }.dropLast(later)
        return TalkLine(id: "wrote", who: .user, words: tree.words, files: Array(files), at: tree.made)
    }

    /// What was said at a task. In a goal the manager's own chat tells what it found right, if that can be read
    /// (`inGoal`).
    private func lines(_ task: TreeTask, _ tree: TaskTree, inGoal heard: Bool?) -> [TalkLine] {
        let agent = task.agent(in: app), who = TalkLine.Who.agent(agent), key = task.id + " "
        let chat = app.chat(of: task)
        var lines = (task.drafts ?? []).map { draft in
            TalkLine(
                id: key + "draft \(draft.number)", who: who, chat: chat?.id, task: task.id, words: draft.words,
                files: (draft.options + draft.views).compactMap(\.picture), at: draft.made)
        }
        for (at, talk) in (task.talk ?? []).enumerated() {
            lines.append(
                TalkLine(
                    id: key + "talk \(at)", who: talk.who == .user ? .user : .manager,
                    to: talk.who == .user ? nil : agent, words: talk.words, files: talk.files ?? [], at: talk.at))
        }
        if let ok = task.approved {
            let picked = [ok.option].compactMap(\.self) + ok.parts.filter(\.isOn).map(\.name)
            let words =
                String(localized: "OK, build it") + (picked.isEmpty ? "" : ": " + picked.joined(separator: ", "))
            lines.append(TalkLine(id: key + "ok", who: .user, words: words, at: ok.at))
        }
        if heard != true, let check = task.check, let words = Self.checked(check) {
            lines.append(TalkLine(id: key + "check", who: .manager, words: words, at: check.at))
        }
        var proof = task.proof
        for (at, round) in (chat.map(rounds) ?? []).enumerated() {
            let id = key + "\(at)"
            switch round.what {
            case .told(.back(let words))?:
                lines.append(
                    TalkLine(id: id + " back", who: .manager, to: agent, words: words, at: round.asked?.at))
            case .user?, .answer?:
                lines += asked(round, id, who, in: chat?.id).map { line in
                    var line = line
                    if line.who != .user { line.task = task.id }
                    return line
                }
            default: break
            }
            // Its draft says what it has to say then.
            guard task.drafts?.contains(where: { round.holds($0.made) }) != true,
                var line = said(round, who, id, in: chat?.id)
            else { continue }
            line.task = task.id
            if let made = proof?.made, round.holds(made) { (line.proof, proof) = (proof, nil) }
            lines.append(line)
        }
        if let proof {
            lines.append(
                TalkLine(
                    id: key + "proof", who: who, chat: chat?.id, task: task.id, words: "", at: proof.made,
                    proof: proof))
        }
        return lines
    }

    /// What the manager found right in a pull request, and how many checks passed on it.
    static func checked(_ check: TreeCheck) -> String? {
        guard var said = check.words else { return nil }
        guard check.passed > 0 else { return said }
        if said.last == "." { said.removeLast() }
        return said + ", " + String(localized: "all \(check.passed) checks passed")
    }

    /// What the user said there, under what `who` had asked them.
    private func asked(_ round: TalkRound, _ id: String, _ who: TalkLine.Who, in chat: String?) -> [TalkLine] {
        var lines: [TalkLine] = [], words = Said()
        switch round.what {
        case .user(let said), .about(_, _, let said): words = said
        case .answer(let question, let said):
            words = said
            lines = [TalkLine(id: id + " asks", who: who, chat: chat, words: question, at: round.asked?.at)]
        default: break
        }
        let pictures = lines.isEmpty && words.files.isEmpty ? ChatPicture.all(round.asked?.steps) : []
        guard round.isUsers, !words.isBlank || !pictures.isEmpty else { return lines }
        return lines + [
            TalkLine(
                id: id + " asked", who: .user, chat: chat, words: words.words, files: words.files,
                at: round.asked?.at, pictures: pictures)
        ]
    }
    private func said(_ round: TalkRound, _ who: TalkLine.Who, _ id: String, in chat: String?) -> TalkLine? {
        round.said.map { TalkLine(id: id + " said", who: who, chat: chat, words: $0.text, at: $0.ended ?? $0.at) }
    }

    /// What was said in a chat. Of one that Kelp can't read it is the last words its row has.
    private func rounds(_ chat: Session) -> [TalkRound] {
        let read = reader.rounds(chat.id, app)
        if !read.isEmpty { return read }
        guard ![.waiting, .working, .error].contains(chat.status), !chat.summary.isEmpty else { return [] }
        return [TalkRound(said: .init(id: "last", role: .agent, text: chat.summary, at: chat.since))]
    }

    /// `lines` with what was `sent` just now, each at its time, until its chat or its task has it.
    static func adding(_ sent: [TalkLine], to lines: [TalkLine]) -> [TalkLine] {
        sent.reduce(into: lines) { lines, new in
            guard let at = new.at,
                !lines.contains(where: {
                    $0.who == .user && $0.words == new.words && $0.at ?? .distantPast > at.addingTimeInterval(-5)
                })
            else { return }
            lines.insert(new, at: (lines.lastIndex { $0.at ?? .distantFuture <= at } ?? -1) + 1)
        }
    }

    /// In the order they were said. One with no time stays after the one before it.
    private static func sorted(_ lines: [TalkLine]) -> [TalkLine] {
        var last = Date.distantPast
        return lines.map { line in
            last = line.at ?? last
            return (line, last)
        }.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element.0)
    }
}

extension TaskTree {
    /// Whether the user said OK to it, so its tasks are on their way or done.
    var isStarted: Bool { ![.draft, .later, .stopped].contains(state) && tasks.contains { $0.state != .dropped } }
}
