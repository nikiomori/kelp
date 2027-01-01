import Core
import DesignKit
import Foundation
import KelpKit
import SwiftUI

/// The whole chat in the reader's language: what the agent says now sentence by sentence, then what is on the page,
/// from the newest text up. A text in that language already stays as it is, and so does one whose original was asked
/// for.
extension ChatModel {
    /// The language the chat's switch is named by. nil where there is no switch.
    var readsIn: Locale.Language? { translator == nil ? nil : reads }

    static func translates(_ id: String, in app: AppModel) -> Bool {
        guard isTranslated(id, in: app) else { return false }
        // Its own from here on, whatever another chat's is.
        if app.uiState[StateKeys.chatTranslated]?[id]?.bool != true { keep(id, true, in: app) }
        return true
    }
    static func isTranslated(_ id: String, in app: AppModel) -> Bool {
        ChatLanguage.translates(
            id, started: app.session(id)?.createdAt ?? .distantPast, chats: app.uiState[StateKeys.chatTranslated],
            new: app.uiState[StateKeys.chatTranslatesNew])
    }

    /// Keeps the switch for a chat, forgetting chats that are gone.
    private static func keep(_ id: String, _ on: Bool, in app: AppModel) {
        var kept: [String: JSONValue] = [:]
        if case .object(let all)? = app.uiState[StateKeys.chatTranslated] {
            kept = all.filter { app.session($0.key) != nil }
        }
        kept[id] = on ? true : nil
        app.uiState[StateKeys.chatTranslated] = .object(kept)
    }

    /// Turns the switch of a chat, which needn't be open, and of those started from now on.
    static func translate(_ id: String, _ on: Bool, in app: AppModel) {
        keep(id, on, in: app)
        app.uiState[StateKeys.chatTranslatesNew] = .object([
            "on": .bool(on), "since": .double(Date().timeIntervalSince1970)
        ])
        AskTold.of(app).again()
    }

    /// Turns this chat's switch.
    func translate(all on: Bool) {
        translates = on
        Self.translate(id, on, in: app)
        translations = [:]
        (settled, made, stuck) = ([:], [:], false)
        translateAll()
    }

    /// A text of the agent's came on the page, or left it.
    func shows(_ turn: Turn, _ on: Bool) {
        if on { onPage.insert(turn.id) } else { onPage.remove(turn.id) }
        if on { translateAll() }
    }

    /// What isn't drawn yet and comes as the user scrolls up: translated ahead, it comes so.
    func awaits(_ items: ArraySlice<ChatItem>) {
        ahead = Set(items.compactMap { $0.turn?.id })
        translateAll()
    }

    /// Words the agent is saying, as far as they are translated.
    func told(_ text: String, open: Bool) -> [ChatMarkdown.Block] {
        told(ChatMarkdown.blocks(text, open: open), open: open)
    }
    func told(_ blocks: [ChatMarkdown.Block], open: Bool) -> [ChatMarkdown.Block] {
        guard translates, !stuck, let pair = readingPair(blocks) else { return blocks }
        return ChatTranslation.told(blocks, known[pair.to] ?? [:], open: open)
    }

    /// Texts that came after `before` start with what was translated while they were written. An older one shows its
    /// original until all of it is.
    func translateNew(after before: Turn?) {
        guard translates, !stuck else { return }
        let from = before.map { before in turns.lastIndex { $0.id == before.id } ?? turns.endIndex } ?? 0
        for turn in turns[from...] where turn != before && waits(turn) {
            let blocks = Self.blocks(turn)
            guard let pair = readingPair(blocks) else { continue }
            translations[turn.id] = ChatTranslation(
                source: turn.text, pair: pair, blocks: ChatTranslation.told(blocks, known[pair.to] ?? [:]))
        }
        translateAll()
    }

    /// Translates until nothing is left. One text goes at a time.
    func translateAll() {
        guard translates, !stuck, wantsLanguages == nil, translating == nil else { return }
        translating = Task { [weak self] in
            while await self?.translateNext() == true {}
            self?.showMade()
            self?.translating = nil
        }
    }

    /// It can't: everything shows as the agent wrote it, until it is tried again.
    func stopTranslating() {
        stuck = true
        translations = translations.filter { settled[$0.key] == $0.value.source }
        Banner.show(
            String(localized: "The answer couldn’t be translated."),
            action: (
                String(localized: "Try Again"),
                { [weak self] in
                    self?.stuck = false
                    self?.translateAll()
                }
            ))
    }

    /// Translates a few sentences more. false when there are none, or it can't go on.
    private func translateNext() async -> Bool {
        guard translates, !stuck, let translator, let next = nextSentences() else { return false }
        if madeAt.duration(to: .now) > .seconds(0.5) { showMade() }
        do {
            let more = try await ChatTranslation.learn(next.sentences, next.pair, by: translator)
            known[next.pair.to, default: [:]].merge(more) { $1 }
        } catch is ChatTranslation.Missing {
            if next.pair.from.languageCode == .english {
                wantsLanguages = WantedLanguages(pair: next.pair, turn: nil)
                return false
            }
            unread.insert(next.pair.from)   // now and then a text looks like some other language: not worth a question
        } catch {
            stopTranslating()
            return false
        }
        return true
    }

    /// The sentences to translate next, few enough that words said meanwhile don't wait long.
    private func nextSentences() -> (sentences: [AttributedString], pair: ChatTranslation.Pair)? {
        func left(_ blocks: [ChatMarkdown.Block], _ pair: ChatTranslation.Pair, open: Bool) -> [AttributedString] {
            Array(ChatTranslation.sentences(blocks, open: open).filter { known[pair.to]?[$0] == nil }.prefix(4))
        }
        if let thought = thoughtInSight {
            let blocks = [ChatMarkdown.Block.text(AttributedString(thought), heading: nil)]
            let pair = readingPair(blocks), some = pair.map { left(blocks, $0, open: true) } ?? []
            if let pair, !some.isEmpty { return (some, pair) }
        }
        let saying = saying
        for (index, text) in saying.enumerated() {
            let open = index == saying.count - 1, blocks = ChatMarkdown.blocks(text, open: open)
            guard let pair = readingPair(blocks) else { continue }
            let some = left(blocks, pair, open: open)
            if !some.isEmpty { return (some, pair) }
        }
        for turn in turns.reversed() where (onPage.contains(turn.id) || ahead.contains(turn.id)) && waits(turn) {
            let blocks = Self.blocks(turn), isNew = translation(of: turn) != nil
            guard let pair = readingPair(blocks) else {
                if isNew { translations[turn.id] = nil }
                settled[turn.id] = turn.text
                continue
            }
            let some = left(blocks, pair, open: false)
            if isNew || some.isEmpty {
                let now = ChatTranslation(
                    source: turn.text, pair: pair, blocks: ChatTranslation.told(blocks, known[pair.to] ?? [:]))
                if isNew { translations[turn.id] = now } else { made[turn.id] = now }
            }
            guard some.isEmpty else { return (some, pair) }
            settled[turn.id] = turn.text
        }
        while let blocks = inSight.last {
            if let pair = readingPair(blocks) {
                let some = left(blocks, pair, open: false)
                if !some.isEmpty { return (some, pair) }
            }
            inSight.removeLast()
        }
        return nil
    }

    /// Words of the agent's that are in no message came on the page.
    func sees(_ blocks: [ChatMarkdown.Block]) {
        guard !blocks.isEmpty, !inSight.contains(blocks) else { return }
        inSight.append(blocks)
        translateAll()
    }

    /// Such words as the switch has them: in their original until all of them are translated.
    func said(_ blocks: [ChatMarkdown.Block]) -> [ChatMarkdown.Block] {
        guard translates, let known = readsIn.flatMap({ known[$0] }) else { return blocks }
        let sentences = ChatTranslation.sentences(blocks)
        guard !sentences.isEmpty, sentences.allSatisfy({ known[$0] != nil }) else { return blocks }
        return ChatTranslation.told(blocks, known)
    }

    /// A line of such words.
    func said(_ line: AttributedString) -> AttributedString {
        said([.text(line, heading: nil)]).first?.texts.first ?? line
    }

    /// Puts what was made of older texts on the page, several at once: each time, every text on it is looked at again.
    private func showMade() {
        guard !made.isEmpty else { return }
        translations.merge(made) { $1 }
        (made, madeAt) = ([:], .now)
    }

    /// Whether `turn` is the agent's own words and isn't done with.
    private func waits(_ turn: Turn) -> Bool {
        turn.role == .agent && turn.printed == nil && settled[turn.id] != turn.text
    }

    private func readingPair(_ blocks: [ChatMarkdown.Block]) -> ChatTranslation.Pair? {
        guard let to = readsIn,
            let from = ChatTranslation.language(blocks, Locale.preferredLanguages + [to.minimalIdentifier]),
            from.languageCode != to.languageCode, !unread.contains(from)
        else { return nil }
        return .init(from: from, to: to)
    }
}

/// A line the agent wrote outside its messages: a step of its plan, a task it gave.
struct ChatSaid: View {
    let line: AttributedString, model: ChatModel
    init(_ text: String, _ model: ChatModel) { self.init(AttributedString(text), model) }
    init(_ line: AttributedString, _ model: ChatModel) { (self.line, self.model) = (line, model) }

    var body: some View {
        Text(model.said(line)).onChange(of: line, initial: true) { model.sees([.text(line, heading: nil)]) }
    }
}
