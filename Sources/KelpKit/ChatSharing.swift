// A chat shown to others by a link: Share… in its menu asks how long and copies the link, and Stop Sharing ends it.
import AppKit
import Core
import CorePhone
import DesignKit

extension SharedChatsEvent: Pushed {
    package var key: String { "" }
    package static var forgottenWith: WatchTopic? { .shares }
}

@MainActor
@_spi(Window) public final class ChatSharing {
    package static func of(_ app: AppModel) -> ChatSharing { app.part { ChatSharing(app) } }

    private unowned let app: AppModel
    private var watched: Watched?
    init(_ app: AppModel) { self.app = app }

    /// Starts following which chats are shared, once, as the sidebar comes up.
    package func follow() {
        watched = Watched(.shares, in: app)
        watched?.key = ""
    }

    private func shared(_ sid: String) -> SharedChat? {
        app.latest(SharedChatsEvent.self)?.chats.first { $0.session == sid }
    }

    /// What the mark of a shared chat says, or nil while the chat isn't shared.
    package func tip(_ sid: String) -> String? {
        shared(sid).map {
            let until = $0.until.formatted(date: .abbreviated, time: .shortened)
            return String(localized: "Anyone with the link can read this chat until \(until)")
        }
    }

    /// Adds Share…, or Stop Sharing while a link shows the chat. An agent whose conversation Kelp can't read has none.
    package func addItem(to menu: NSMenu, _ sid: String) {
        guard Session.readsTurns(of: app.session(sid)?.agent) else { return }
        if shared(sid) != nil {
            menu.add(String(localized: "Stop Sharing")) { [app] in Task { await app.call(PhoneUnshare(id: sid)) } }
        } else {
            menu.add(String(localized: "Share…")) { [self] in Task { await share(sid) } }
        }
    }

    private func share(_ sid: String) async {
        guard let title = app.session(sid)?.displayTitle, let phone = await app.call(PhoneStatus()) else { return }
        guard phone.address != nil else {
            // The link opens at the address phones use, so there is none to make yet.
            let why = phone.error ?? String(localized: "Turn on Phone in Settings to share a chat.")
            return Banner.show(
                why, style: .error,
                action: (
                    String(localized: "Open Settings"),
                    { [app] in app.extensions.run("workbench.openSettings", ["section": .string("phone")]) }
                ))
        }
        let (question, times) = Self.question(title, tailnetOnly: phone.via == "tailscale")
        guard await runSheet(question) == .alertFirstButtonReturn,
            let made = await app.call(PhoneShare(id: sid, time: ShareTime.allCases[times.selectedSegment]))
        else { return }
        copyText(made.link)
        Banner.show(String(localized: "Link copied"), style: .done)
    }

    /// The sheet that says who will read what, and asks for how long.
    static func question(_ title: String, tailnetOnly: Bool) -> (NSAlert, CapsuleSegments) {
        var detail = String(
            localized:
                "Anyone with the link can read this chat’s prompts and answers, and new ones as they come. They can’t reply."
        )
        if tailnetOnly { detail += " " + String(localized: "With Tailscale, only people in your tailnet can open it.") }
        let alert = NSAlert(
            question: String(localized: "Share “\(title)”"), detail: detail, action: String(localized: "Copy Link"))
        let words = String(localized: "Link stops working after")
        let times = CapsuleSegments(labels: ShareTime.allCases.map(name), name: words)
        times.selectedSegment = ShareTime.allCases.firstIndex(of: .day) ?? 0
        let stack = NSStackView(views: [NSTextField(labelWithString: words), times])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gap
        alert.accessoryView = accessory(stack)
        return (alert, times)
    }

    private static func name(_ time: ShareTime) -> String {
        switch time {
        case .hour: String(localized: "1 hour")
        case .day: String(localized: "1 day")
        case .week: String(localized: "1 week")
        }
    }
}
