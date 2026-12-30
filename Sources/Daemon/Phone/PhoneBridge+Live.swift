import AgentData
import Agents
import Core
import Foundation

// A chat that is open on a phone, with the words its agent is writing. The page asks again as soon as it has an answer,
// and an answer waits until there is something new. So a slow connection gets fewer answers with more in each, nothing
// piles up on the way, and a page nobody looks at, which doesn't ask, gets nothing.
// Limit: the words of Antigravity, Cursor, Droid and a bot come once their file has them, and Crush's as its file
// grows. A shared chat's page shows finished messages alone.

/// A chat as phones show it.
struct PhoneChat {
    let file: ChatFile, screen = SaidOnScreen()
    /// The conversation as it was last read, its `version` then, and when to look again.
    var turns: [ConversationTurns.Turn] = [], version: String?, next = Date.distantPast
    /// What the agent had said when a new prompt came: words read off a screen stay there until the turn begins.
    var past: [String] = []
    /// The conversations that phones were given last, by their fingerprints.
    private(set) var given: [(print: String, turns: [JSONValue])] = []
    var asked = Date()

    var prompt: ConversationTurns.Turn? { turns.last { $0.role == .user } }
    /// What the file has of the agent's words of this turn.
    var written: String {
        let turn = turns.reversed().prefix { $0.role != .user || $0.amid }.filter { $0.role == .agent }
        return turn.reversed().map(\.text).joined(separator: "\n\n")
    }

    mutating func give(_ turns: [JSONValue], as print: String) {
        given = given.filter { $0.print != print }.suffix(7) + [(print, turns)]
    }
}

extension PhoneBridge {
    /// Answers GET agents/<id> {seen, live}: the agent, and its conversation unless the page shows it already (`seen`).
    /// A page that says it is `live` gets the words that are being written too, and then only what changed.
    func conversation(of session: Session, _ sent: JSONValue?, for device: String) async -> Reply {
        let seen = sent?["seen"]?.string
        let live = sent?["live"]?.bool == true ? await liveFields(of: session.id, seen: seen) : nil
        guard devices[device] != nil else { return .failed(401, "Phone is no longer paired.") }   // it may have waited
        if let live, live["turns"] == nil { return Reply(status: 200, body: .object(live)) }
        var agent = agent(session)
        if let live {
            agent.merge(live) { $1 }
        } else {
            agent.merge(await conversationFields(of: session, seen: seen)) { $1 }
        }
        return Reply(status: 200, body: .object(agent))
    }

    /// The conversation fields for a page that is `live`, which they say too while more may come soon. A page that
    /// shows `seen` gets what changed since, once something has, or `same` after `wait`: a relay waits 20 s for the
    /// Mac. nil where Kelp can't read the chat's turns or it doesn't run.
    func liveFields(of id: String, seen: String?, wait: TimeInterval = 15) async -> [String: JSONValue]? {
        let until = Date(timeIntervalSinceNow: wait)
        while let ls = live[id] {
            // Between two answers, so that three go out a second at most.
            if seen != nil, !(await waitWhileActive(.milliseconds(300))) { return nil }
            guard let (turns, language) = await look(at: ls) else { return nil }
            let print = String(UInt(bitPattern: [.array(turns), language ?? .null].hashValue), radix: 36)
            var fields: [String: JSONValue] = ["conversation": .string(print)]
            fields["translate"] = language
            // The file may get the last words a little after the turn's end.
            let session = ls.snapshot, since = session.statusAt?.timeIntervalSinceNow ?? -.infinity
            let goesOn = session.status == .working || since > -10
            if goesOn { fields["live"] = true }
            if print != seen {
                let known = chats[id]?.given.first { $0.print == seen }?.turns
                chats[id]?.give(turns, as: print)
                let new = known.map { Self.changes(from: $0, to: turns) } ?? ["turns": .array(turns)]
                return fields.merging(new) { $1 }
            }
            if !goesOn || Date() > until {
                fields["same"] = true
                return fields
            }
        }
        return nil
    }

    /// What a phone shows of the chat now, and how the chat's language stands (`translate`).
    private func look(at ls: LiveSession) async -> (turns: [JSONValue], language: JSONValue?)? {
        let session = ls.snapshot, id = session.id
        guard Session.readsTurns(of: session.agent) else { return nil }
        if chats[id] == nil {
            // Limit: four chats are kept. A phone gets the whole conversation again where others took its place.
            if chats.count > 3, let last = chats.min(by: { $0.value.asked < $1.value.asked }) { chats[last.key] = nil }
            chats[id] = PhoneChat(file: ChatFile(WorkReader(live, setup.agentUsage)))
        }
        chats[id]?.asked = Date()
        let prompt = chats[id]?.prompt, wasRead = chats[id]?.version != nil
        await read(ls, session)
        guard let screen = chats[id]?.screen else { return nil }
        let isDrawn = DrawnWords.agents.contains(session.agent ?? "")
        var said = isDrawn ? [] : ls.saying
        if isDrawn {
            said = await offloaded { Log.session.attempt("reading a screen") { try screen.texts(of: ls) } ?? [] } ?? []
        }
        said = said.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if wasRead, let new = chats[id]?.prompt, new != prompt { chats[id]?.past = said }
        guard var chat = chats[id] else { return nil }
        var words = SaidWords.left(
            of: Array(said.drop { isDrawn && chat.past.contains($0) }), in: chat.written, drawn: isDrawn,
            over: session.status != .working)
        if let last = words.popLast() { words.append(SaidWords.closed(last)) }
        var saying = words.joined(separator: "\n\n")
        let language = translate(&chat.turns, saying: &saying, of: session)
        if !saying.isEmpty {
            if chat.turns.last?.role == .agent {
                chat.turns[chat.turns.count - 1].text += "\n\n" + saying
            } else {
                chat.turns.append(.init(role: .agent, text: saying))
            }
        }
        return (Self.shown(chat.turns, in: session.cwd), language)
    }

    /// Reads the conversation again if it changed. A file is looked at a tenth of the time at most, a host's every
    /// three seconds.
    private func read(_ ls: LiveSession, _ session: Session) async {
        guard let chat = chats[session.id], chat.next < Date() else { return }
        let conversations = conversations, file = chat.file, began = Date()
        let isHere = conversations.host(of: session) == nil
        // The file keeps a message that the agent took back.
        let back = ls.state.withLock { $0.kept.takenBack }.map { "\($0)" } ?? ""
        let version = (await offloaded { file.version(of: ls) } ?? "") + back
        if version != chat.version {
            let read =
                await offloaded { conversations.phoneConversation(of: session, live: ls, steps: true) }?.turns ?? []
            if isHere || !read.isEmpty || chat.turns.isEmpty {   // else the host is away
                chats[session.id]?.turns = read
                chats[session.id]?.version = version
            }
        }
        chats[session.id]?.next = Date(timeIntervalSinceNow: isHere ? 10 * began.distance(to: Date()) : 3)
    }

    /// What a page that shows `known` lacks of `turns`: of what it has, `skip` turns at the start are gone, `count` are
    /// there now, and those that `changed` each come with their place, whole. Of a turn that only has other words from
    /// some place on, those come with that place, in UTF-16 as a page counts.
    static func changes(from known: [JSONValue], to turns: [JSONValue]) -> [String: JSONValue] {
        let skip = turns.first.flatMap(known.firstIndex(of:)) ?? 0
        let changed = turns.enumerated().compactMap { index, turn -> JSONValue? in
            guard known.indices.contains(index + skip) else { return .array([.int(index), turn]) }
            guard known[index + skip] != turn else { return nil }
            guard case .object(var before) = known[index + skip], case .object(var now) = turn,
                let old = before.removeValue(forKey: "text")?.string, let new = now.removeValue(forKey: "text")?.string,
                before == now
            else { return .array([.int(index), turn]) }
            let same = zip(old.unicodeScalars, new.unicodeScalars).prefix { $0 == $1 }.map(\.0)
            let end = String(String.UnicodeScalarView(new.unicodeScalars.dropFirst(same.count)))
            return .array([.int(index), .string(end), .int(same.reduce(0) { $0 + UTF16.width($1) })])
        }
        return ["skip": .int(skip), "count": .int(turns.count), "changed": .array(changed)]
    }
}
