// How built-ins post notifications through the shell, and answer an agent's permission request from outside the window.
import Agents
import AppKit
import Core
@preconcurrency import UserNotifications   // the notification center and its settings aren't marked Sendable

/// The notification calls that built-ins can make on the shell (`Notifier` does the work in the running app).
@MainActor
package enum Notifications {
    /// Shows a built-in's notification under the shell's rules: it is held while you type, and becomes a banner in Kelp
    /// when macOS notifications are turned off. `id` identifies it, so a notification
    /// added again under the same id may show silently. `goingOn` lists the sessions the notification is about; its
    /// Continue button (on the macOS banner or on Kelp's own banner) tells each of them to go on.
    /// `opens` runs when the user clicks it, once Kelp is in front.
    package static func notifyUser(
        _ app: AppModel, _ id: String, _ content: UNNotificationContent, goingOn ids: [String] = [],
        opens: (@MainActor () -> Void)? = nil
    ) {
        if let opens {
            app.notifier?.opens[id] = opens
            app.notifier?.postAlert(id, content, action: (String(localized: "Show"), opens))
            return
        }
        guard let first = ids.first, let told = content.mutableCopy() as? UNMutableNotificationContent else {
            return app.notifier?.postAlert(id, content, action: nil) ?? ()
        }
        told.categoryIdentifier = Notifier.goOnCategory
        told.userInfo["session"] = first
        told.userInfo["sessions"] = ids
        app.notifier?.postAlert(id, told, action: (String(localized: "Continue"), { goOn(app, ids) }))
    }

    /// The user paused at a web page: a video they `watched` ended, or they closed a tab and no other for a moment (the
    /// next click would take the card away). What finished meanwhile is told then.
    package static func pause(_ app: AppModel, watched: Bool = false) {
        guard let notifier = app.notifier, app.workbench.isAtPage else { return }
        notifier.closing.cancel()
        if watched { return notifier.pause(watched: true) }
        notifier.closing.after(1) { if app.workbench.isAtPage { notifier.pause() } }
    }

    /// Takes a notification away from Notification Center, and what a click on it would do.
    package static func takeBack(_ app: AppModel, _ id: String) {
        app.notifier?.opens[id] = nil
        app.notifier?.dropHeld(id)
        app.notifier?.center?.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Handles Continue on a `goingOn` notification. It sends "continue" to each session in `ids` that is still done
    /// or failed, so a session the user already went on with isn't told twice.
    static func goOn(_ app: AppModel, _ ids: [String]) {
        let still = ids.filter { id in app.session(id).map { [.done, .error].contains($0.status) } ?? false }
        Task { for id in still { _ = await app.call(SessionSend(id: id, text: "continue", enter: true)) } }
    }

    /// Answers a permission request from outside Kelp's window (the card on the agent strip), as its banner does.
    /// `run` is the database run whose change was shown, so the answer goes to that change (`SessionChoose.run`).
    package static func answer(_ app: AppModel, _ id: String, _ action: String, question: String?, run: String? = nil) {
        app.notifier?.answer(id, action, question: question, run: run)
    }

    /// The button that lets a chat change databases without asking, beside Allow wherever the change's rows show.
    package static var allowAll: String { String(localized: "Allow All in This Chat") }

    /// Allows the change `run` and every other that the chat `id` makes, until Ask Again. If the change no longer
    /// waits, nothing is allowed, and the chat comes up instead, as for an answer.
    package static func allowAll(_ app: AppModel, _ id: String, run: String) {
        Task {
            let ok = await app.call(DatabaseAllowAll(session: id, on: true, run: run)) ?? false
            if !ok { app.workbench.focus(session: id) }
        }
    }
}

extension Notifier {
    /// Posts a built-in's notification (`Notifications.notifyUser`) now, or once typing stops.
    func postAlert(
        _ id: String, _ content: UNNotificationContent, action: (title: String, run: @MainActor () -> Void)?
    ) {
        alert(id) { [self] in deliver(id, content, action: action) }
    }
}
