// What a chat's news says: on its banner, and aloud to who looks at the chat.
import AppKit
import Core

extension Notifier {
    /// The chat in front of the user gets no banner. VoiceOver says what one would, because the words that change on
    /// screen tell nothing to who doesn't see them. Of an answer only that it is there: it is read a moment later.
    func sayInSight(_ chat: Session) {
        guard looksAt(chat), !Mutes.isMuted(chat, in: app) else { return }
        let (title, body) = words(of: chat)
        speak(chat.status == .done ? title : [title, body].joined(separator: ": "))
    }

    /// The banner's title and text; with `again` it is the one reminder of a question.
    func words(of chat: Session, again: Bool = false) -> (title: String, body: String) {
        let name = app.catalog.displayName(chat), plans = app.extensions.all.plans
        var title =
            (chat.limitHit == nil ? nil : plans?.title(name, chat))
            ?? name
            + (again
                ? String(localized: " still needs you")
                : chat.status == .waiting
                    ? String(localized: " needs you")
                    : chat.status == .error ? String(localized: " ran into an error") : String(localized: " finished"))
        // What Overview says by itself goes by the name it was planned under.
        if chat.status == .done, chat.limitHit == nil, let planned = chat.planned(app) { title = planned.routine.name }
        let body =
            chat.limitHit.flatMap { plans?.banner($0) }
            ?? (chat.summary.isEmpty
                ? (chat.status == .waiting
                    ? String(localized: "Waiting for your answer")
                    : String(localized: "Ready for review")) : chat.summary)
        return (title, body)
    }
}
