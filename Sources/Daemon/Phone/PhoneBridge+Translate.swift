import AgentData
import Agents
import Core
import Foundation

// A chat in the reader's language on the phone. macOS translates only for an app, so Kelp's window does it, and keeps
// the chat's switch, which is the one in its own chat. While Kelp is closed the phone shows what the agent wrote.

/// What was translated for the phones.
struct PhoneTranslations {
    /// The Mac's languages. None before macOS 26.4, whose translator can't keep bold and code in place.
    var mine: [String] = {
        guard #available(macOS 26.4, *) else { return [] }
        return Locale.preferredLanguages
    }()
    /// The agents' words by what they were before.
    /// Limit: forgotten once they are over 4 MB, since they are made again as a chat is read.
    private(set) var made: [String: String] = [:]
    private var bytes = 0
    /// The chats whose words the window has now.
    var busy: Set<String> = []
    /// What keeps the Mac from translating: Kelp is closed there, it doesn't have the languages yet, or it couldn't.
    enum Off: String { case closed, language, failed }
    /// The window couldn't, so it isn't asked again before then.
    var trouble: (why: Off, until: Date)?

    mutating func keep(_ text: String, _ other: String) {
        if bytes > 4 << 20 { (made, bytes) = ([:], 0) }
        made[text] = other
        bytes += text.utf8.count + other.utf8.count
    }
}

extension PhoneBridge {
    private var window: Int? { clients?.apps.max() }

    /// Puts the agent's words among `turns`, and those it is writing (`saying`), in the reader's language as far as
    /// they are translated, and has more made. Returns how the chat's switch stands for the page: the language (`to`),
    /// whether it is `on`, whether some words are still as the agent wrote them (`left`), and what keeps the Mac from
    /// translating (`off`). nil where the phone has no switch.
    func translate(
        _ turns: inout [ConversationTurns.Turn], saying: inout String, of session: Session
    ) -> JSONValue? {
        guard session.role == nil, !session.isBotChat, !turns.isEmpty,
            let to = ChatLanguage.reading(translations.mine)?.languageCode?.identifier
        else { return nil }
        let on = translates(session)
        var state: [String: JSONValue] = ["to": .string(to), "on": .bool(on)]
        let trouble = translations.trouble.flatMap { on && $0.until > Date() ? $0.why : nil }
        state["off"] = (window == nil ? .closed : trouble).map { .string($0.rawValue) }
        guard on else { return .object(state) }
        var left: [String] = [], done = 0
        saying = told(saying, isWhole: false, &left)
        for index in turns.indices.reversed() where turns[index].role == .agent {
            let before = left.count
            turns[index].text = told(turns[index].text, &left)
            if left.count == before { done += turns[index].text.utf8.count }
        }
        guard !left.isEmpty else { return .object(state) }
        state["left"] = true
        if state["off"] == nil { learn(left, after: done, for: session.id) }
        return .object(state)
    }

    /// `text` as far as it is translated: whole, or by the paragraphs that were while it was written. A paragraph is
    /// once it is whole. What isn't translated yet goes to `left`.
    private func told(_ text: String, isWhole: Bool = true, _ left: inout [String]) -> String {
        let made = translations.made
        if let whole = made[text] { return whole }
        let parts = SaidWords.paragraphs(text)
        guard !isWhole || parts.contains(where: { made[$0] != nil }) else {
            left.append(text)
            return text
        }
        left += parts.dropLast(isWhole ? 0 : 1).filter { made[$0] == nil }
        return parts.map { made[$0] ?? $0 }.joined(separator: "\n\n")
    }

    private func translates(_ session: Session) -> Bool {
        func kept(_ key: String) -> JSONValue? {
            Log.store.attempt("the chats' language") { try store.uiState(prefix: key)[key] } ?? nil
        }
        return ChatLanguage.translates(
            session.id, started: session.createdAt, chats: kept(StateKeys.chatTranslated),
            new: kept(StateKeys.chatTranslatesNew))
    }

    /// Has the first of `texts` translated, for the page's next read. Each time it is more of them than the `done`
    /// bytes before, because the page reads the whole conversation again after it.
    /// Limit: 32 KB at once. macOS translates about a kilobyte a second, and the answer is waited for two minutes.
    private func learn(_ texts: [String], after done: Int, for chat: String) {
        guard translations.busy.insert(chat).inserted else { return }
        var room = min(max(4 << 10, done * 3), 32 << 10)
        let next = texts.prefix { text in
            defer { room -= text.utf8.count }
            return room > 0
        }
        Task {
            var trouble: PhoneTranslations.Off? = .failed
            do {
                let (made, lacks) = try await tell(chat, texts: Array(next))
                trouble = lacks ? .language : made.isEmpty ? .failed : nil
                // One that alone couldn't be translated stays as it is.
                for text in next { (made[text] ?? (trouble == nil ? text : nil)).map { translations.keep(text, $0) } }
            } catch {
                Log.session.error("translating for a phone: \(error)")
                if window == nil { trouble = nil }   // Kelp was closed meanwhile, which the next read says
            }
            translations.trouble = trouble.map { ($0, Date(timeIntervalSinceNow: 60)) }
            translations.busy.remove(chat)
        }
    }

    /// POST agents/<id>/translate {on}: turns the chat's switch.
    func translate(_ sent: JSONValue?, _ session: Session) async throws -> Reply {
        guard let on = sent?["on"]?.bool else { return .failed(400, "Send {\"on\"}.") }
        guard window != nil else { return .failed(503, "Open Kelp on your Mac first.") }
        _ = try await tell(session.id, on: on)
        translations.trouble = nil
        return Reply(status: 204)
    }

    /// Sends the window a `PhoneTranslateEvent`, and waits for its answer.
    private func tell(
        _ chat: String, on: Bool? = nil, texts: [String]? = nil
    ) async throws -> (made: [String: String], lacks: Bool) {
        guard let clients, let window else { throw RPCError.internalError("Kelp's window is closed.") }
        let request = UUID().uuidString
        let answer = try await clients.reply(to: request, from: [window], within: 120) {
            clients.notify(
                PhoneTranslateEvent(request: request, session: chat, on: on, texts: texts), to: [window])
        }
        guard case .object(let made)? = answer["texts"] else { return ([:], false) }
        return (made.compactMapValues(\.string), answer["lacks"]?.bool == true)
    }
}

extension PhoneTranslated: Handled {
    /// After the switch, which the window saves before it answers.
    static var inOrder: Bool { true }
    var fence: Fence { Fence(onlyFromKelp: "Only Kelp's window translates for a phone.") }
    func handle(_ clients: Clients) throws -> Done {
        clients.answer(request, .success(try params() ?? .null))
        return Done()
    }
}
