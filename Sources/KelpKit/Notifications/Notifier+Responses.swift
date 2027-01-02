// How the buttons on a banner (Allow, Deny, This Session, a reply or Continue) answer an agent without bringing Kelp
// forward.
import Agents
import AppKit
import Core
@preconcurrency import UserNotifications   // the notification center and its settings aren't marked Sendable

extension Notifier {
    /// The banner category for a permission whose agent offers to stop asking (`Session.allowsForSession`): This
    /// Session between Allow and Deny.
    static let sessionCategory = "permissionSession"

    /// Returns the banner's category, which says what it can answer: a permission (Allow / Deny, and This Session when
    /// the agent offers to stop asking), or a reply typed to an agent back at its prompt (or its Continue,
    /// `QuickReply.goOn`). A question with a menu of its own (AskUserQuestion) gets neither, because typed text would
    /// wait behind the menu.
    static func category(_ session: Session) -> String? {
        guard session.asksPermission else { return QuickReply.fits(session) ? "reply" : nil }
        return session.allowsForSession == nil ? "permission" : sessionCategory
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    )
        async
    {
        let shown = response.notification.request.identifier
        if let open = await MainActor.run(body: { opens.removeValue(forKey: shown) }) {
            await MainActor.run {
                NSApp.activate()
                open()
            }
            return
        }
        if let uri = response.notification.request.content.userInfo["uri"] as? String {
            await MainActor.run {
                NSApp.activate()
                app.workbench.open(uri)
            }
            return
        }
        guard let id = response.notification.request.content.userInfo["session"] as? String else { return }
        let action = response.actionIdentifier
        let reply = action == "goOn" ? QuickReply.goOn.text : (response as? UNTextInputNotificationResponse)?.userText
        let all = response.notification.request.content.userInfo["sessions"] as? [String] ?? [id]
        let question = response.notification.request.content.userInfo["question"] as? String
        let questionId = response.notification.request.content.userInfo["questionId"] as? String
        await MainActor.run {
            if action == "continue" {
                Notifications.goOn(app, all)
                return
            }
            if action == "reply" || action == "goOn", let reply,
                !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                // Send the reply without bringing Kelp forward. If the send is refused (a half-typed line in the
                // prompt), show the agent along with the error banner.
                Task {
                    if await app.call(SessionSend(id: id, text: reply, enter: true)) == nil {
                        NSApp.activate()
                        app.workbench.focus(session: id)
                    }
                }
                return
            }
            guard ["allow", "deny", "session"].contains(action) else {
                NSApp.activate()
                app.workbench.focus(session: id)
                return
            }
            answer(id, action, question: question, questionId: questionId)
        }
    }

    /// Answers a permission request without bringing Kelp forward. If the agent's menu is gone (answered in the
    /// terminal, or another menu is up), it shows the agent instead.
    func answer(_ id: String, _ action: String, question: String?, questionId: String? = nil, run: String? = nil) {
        let choice = SessionChoose(id: id, answer: action, question: question, run: run, questionId: questionId)
        Task {
            let ok = await app.call(choice) ?? false
            if !ok {
                NSApp.activate()
                app.workbench.focus(session: id)
            }
        }
    }
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async
        -> UNNotificationPresentationOptions
    {
        [.banner, .sound]
    }
}
