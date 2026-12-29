import Foundation
import KelpKit

extension ChatTranslation {
    /// What the window has translated of the chat `id` while it is open there.
    @MainActor static func known(of id: String, in app: AppModel) -> Known {
        guard let chat = SessionTab.of(id, in: app)?.pane.chat?.model, let to = chat.readsIn else { return [:] }
        return chat.known[to] ?? [:]
    }

    /// Whole texts in the language a chat is read in, by what each was before. One in that language already is as it
    /// was written, and one that couldn't be translated isn't there. `lacks`: this Mac doesn't have the languages yet.
    /// Sentences that are `known` already aren't translated again.
    static func whole(
        _ texts: [String], by translator: Translator, _ mine: [String] = Locale.preferredLanguages, known: Known = [:]
    ) async -> (made: [String: String], lacks: Bool) {
        guard let to = reading(mine) else { return ([:], false) }
        var known = known, made: [String: String] = [:], lacks = false
        for text in texts where !Task.isCancelled {
            let blocks = ChatMarkdown.blocks(text)
            guard let from = language(blocks, mine), from.languageCode != to.languageCode else {
                made[text] = text
                continue
            }
            let left = sentences(blocks).filter { known[$0] == nil }
            do {
                if !left.isEmpty {
                    known.merge(try await learn(left, Pair(from: from, to: to), by: translator)) { $1 }
                }
                made[text] = ChatMarkdown.source(told(blocks, known))
            } catch {
                // Now and then a text looks like some other language, which this Mac doesn't have.
                let missing = error is Missing, english = from.languageCode == .english
                made[text] = missing && !english ? text : nil
                lacks = lacks || missing && english
            }
        }
        return (made, lacks)
    }
}
