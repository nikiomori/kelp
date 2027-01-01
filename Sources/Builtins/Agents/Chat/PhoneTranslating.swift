import Core
import CorePhone
import KelpKit

/// A chat in the reader's language on the phone: kelpd asks the window for it, because macOS translates only for an
/// app, and the window keeps the chat's switch.
@MainActor
enum PhoneTranslating {
    static func asked(_ event: PhoneTranslateEvent, app: AppModel) {
        if let on = event.on {
            if let chat = SessionTab.of(event.session, in: app)?.pane.chat?.model {
                chat.translate(all: on)
            } else {
                ChatModel.translate(event.session, on, in: app)
            }
        }
        Task {
            var made: [String: String] = [:], lacks = false
            if let texts = event.texts, let mac = ChatTranslation.mac {
                let known = ChatTranslation.known(of: event.session, in: app)
                (made, lacks) = await ChatTranslation.whole(texts, by: mac, known: known)
            }
            for asks in event.asks ?? [] {
                do {
                    let told = try await AskTold.of(app).made(asks)
                    for words in asks.all { made[words] = told[words] ?? words }
                } catch { lacks = lacks || error is ChatTranslation.Missing }
            }
            app.notify { [made, lacks] in PhoneTranslated(request: event.request, texts: made, lacks: lacks) }
        }
    }
}
