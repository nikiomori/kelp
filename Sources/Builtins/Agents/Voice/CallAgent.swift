import Core
import DesignKit
import Foundation
import KelpKit

// The agent's side of a call: who speaks for it, and what it asks.

extension Call {
    static func speaker(_ app: AppModel) -> Speaker {
        { model, happened, before, said in
            let ask = UUID().uuidString, hears = NSObject()
            track(owner: hears, now: false) {
                app.latest(AsideEvent.self, ask)?.text
            } changed: {
                if let text = $0 { said(text) }
            }
            defer { withExtendedLifetime(hears) {} }
            return try await app.get(SessionSpeak(id: model.id, ask: ask, happened: happened, before: before))
        }
    }
}

extension ChatModel {
    /// What the agent asks, as it is said aloud. Of a permission it says only that: a command is no use to the ear.
    var question: String? {
        guard let session, session.status == .waiting else { return nil }
        let name = app.catalog.name(session.agent)
        if needsClick { return String(localized: "\(name) needs your permission. That takes a click in the chat.") }
        let question = AskTold.of(app).line(session) ?? session.summary
        return question.isEmpty ? String(localized: "\(name) asks something.") : question
    }
    /// Whether it waits for what no voice may give: a word that was misheard would allow something. So only a question
    /// the agent put in words of its own is answered aloud, and not a menu that was read off its terminal.
    var needsClick: Bool {
        guard let session, session.status == .waiting else { return false }
        if session.asksPermission || session.asksWhole != nil { return true }
        return session.questions == nil && StripCardKind.of(session) != .reply
    }
    var choicesSaid: String {
        guard case .choices(let all)? = asks else { return "" }
        return " (" + all.joined(separator: " / ") + ")"
    }
}
