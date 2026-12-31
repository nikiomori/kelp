import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// The "overview:" screen. What needs doing is typed over its lists or in the chat with the agent that manages the
/// goals, which goes on the page's stage when the user asks for it. Closed, the chat goes on, and what it asks comes up
/// on the stage by itself.
@MainActor
final class OverviewTab: TabContent {
    let uri: String
    var view: NSView { page }
    let title = String(localized: "Agents Overview")
    let icon: NSImage? = .symbol("rectangle.3.group")
    private let app: AppModel
    let field = OverviewField(), place = OverviewPlace()
    private let page: OverviewPageHost
    /// The chat on the stage, while it is there.
    var pane: ManagerPane? { place.pane?.window == nil ? nil : place.pane }

    init(uri: String, app: AppModel) {
        self.uri = uri
        self.app = app
        page = OverviewPageHost(OverviewView(app: app, place: place, field: field), place: place)
        field.onSend = { [weak self] in self?.send($0) }
        // The chat is asked for from everywhere (`Workbench.chatOnPage`), and left by going to something else here.
        track(owner: self) { [app] in
            app.workbench.chatOnPage
        } changed: { [place] chat in
            if chat == nil { if place.page == .chat { place.back() } } else if place.page != .chat { place.show(.chat) }
        }
        track(owner: self) { [place] in
            place.page
        } changed: { [app] page in
            if page != .chat, app.workbench.chatOnPage != nil { app.workbench.chatOnPage = nil }
        }
        track(owner: self) { [app] in
            app.settings[SettingKeys.overviewAgent]
        } changed: { [weak self] agent in
            self?.answers(agent)
        }
        // What the user went to on the stage takes the keyboard, so ↩ and Esc are for it.
        track(owner: self) { [place] in
            place.steps
        } changed: { [page] _ in
            page.follow()
        }
    }

    func zoomContent(by step: Double?) -> Bool { pane?.session.zoomContent(by: step) == true }

    /// Whether it's talked to from the Mac too, and not only from a phone.
    static func talksHere(_ app: AppModel) -> Bool { app.settings[SettingKeys.overviewTalk] == "everywhere" }

    /// The keyboard goes to the chat while it is on the stage, to the question there, or to the field when there is
    /// none.
    func focus() {
        // Asked for again right after it was left, the chat was never seen to be gone.
        if app.workbench.chatOnPage != nil, place.page != .chat { place.show(.chat) }
        if place.page == .chat {
            place.wantsChat = true
            pane?.takeFocus()
        } else if Self.talksHere(app), OverviewNeed.all(app).isEmpty {
            field.focus()
        } else {
            page.focus()
        }
    }

    /// The chat goes from the stage once another agent is picked to answer; one at work or with a question open is
    /// finished first.
    private func answers(_ agent: String) {
        guard let chat = app.workbench.chatOnPage.flatMap(app.session), chat.agent != agent,
            ![.working, .waiting].contains(chat.status)
        else { return }
        app.workbench.chatOnPage = nil
    }

    /// Gives the manager what's typed, and shows the chat with it. The words stay in the field until it has them, so a
    /// refusal loses nothing. While it asks something itself its chat opens instead, because the words would answer
    /// its question.
    func send(_ words: String) {
        guard !field.sending else { return }
        if let chat = app.workbench.overviewChat, chat.status == .waiting { return open(chat) }
        field.sending = true
        Task { [field, app, place, steps = place.steps] in
            defer { field.sending = false }
            guard let chat = await app.call(OverviewSend(text: words)) else { return }
            app.upsert(chat)
            field.text = ""
            if place.steps == steps { open(chat) }   // or they went elsewhere meanwhile
        }
    }

    private func open(_ chat: Session) {
        place.wantsChat = true
        app.workbench.chatOnPage = chat.id
    }
}
