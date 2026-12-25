// What the chats have to say while the user is at a web page: a question shows beside its chat's icon at once, and
// finished work waits for a pause, its mark aside.
import AppKit
import Core
import DesignKit

extension Notifier {
    /// Takes what a chat has to say while the user is at a web page. False when a notification has to say it.
    func saidBesidePage(_ chat: Session, holding: Bool) -> Bool {
        let bench = app.workbench
        guard bench.isAtPage, chat.limitHit == nil else { return false }
        // With nobody at the Mac, the notification's sound calls them, and it stays in Notification Center.
        if chat.status == .waiting { return bench.asksBeside(chat) && isAnyoneHere() }
        guard holding, app.settings[SettingKeys.holdBanners] else { return false }
        held.removeAll { $0.id == chat.id }
        held.append(chat)
        return true
    }

    /// Going back to the chats is a pause too.
    func followPage() {
        track(owner: self, now: false) { [app] in
            app.workbench.placeInFront
        } changed: { [weak self] in
            if !$0 { self?.pause() }
        }
    }

    /// The user paused: a video they `watched` ended, they closed a tab, or they went back to the chats. What finished
    /// meanwhile is told in one card (`Workbench.tellNews`), or by a notification where they wouldn't see the card.
    func pause(watched: Bool = false) {
        let ready = stillNews(), bench = app.workbench
        guard !ready.isEmpty else { return held = [] }
        if bench.isBeforeUser, let tell = bench.tellNews {
            if tell(ready, watched) { return held = [] }
            if bench.isAtPage { return }   // a question shows, which comes first: they wait for the next pause
        }
        postNews()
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
