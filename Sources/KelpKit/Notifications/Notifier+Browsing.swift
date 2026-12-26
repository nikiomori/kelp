// What the chats have to say while the user is at a web page: a question shows under its chat's name, and finished work
// in the count at the top of the window (`AgentsPill`), so nothing else comes over the page.
import AppKit
import Core
import DesignKit

extension Notifier {
    /// Takes what a chat has to say while the user is at a web page. False when a notification has to say it: with
    /// nobody at the Mac its sound calls them, and it stays in Notification Center.
    func saidBesidePage(_ chat: Session) -> Bool {
        let bench = app.workbench
        guard bench.isAtPage, chat.limitHit == nil else { return false }
        if chat.status == .waiting { return bench.asksBeside(chat) && isAnyoneHere() }
        // Focus Mode puts the count away, and a chat whose pull request is followed isn't in it.
        guard !bench.inFocusMode, isAnyoneHere(), !(chat.status == .done && chat.followed) else { return false }
        let ended = chat.status == .error ? String(localized: " ran into an error") : String(localized: " finished")
        Banner.speak(app.catalog.displayName(chat) + ended)
        return true
    }

    /// What was held and is still news. An agent the user looked at, here or on the phone, or one that moved on
    /// (answered, working again), needs no word. One that Kelp paused since does.
    func stillNews() -> [Session] {
        held.filter { chat in
            guard let now = app.session(chat.id) else { return false }
            return now.shownStatus == chat.shownStatus && (now.unread || !chat.unread)
                && !(app.workbench.windowInFront() != nil && app.workbench.isViewing(session: chat.id))
                && !Mutes.isMuted(chat, in: app)
        }
    }
}
