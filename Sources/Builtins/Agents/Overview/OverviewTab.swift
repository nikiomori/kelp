import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// The "overview:" screen: the list, and beside it the conversation that is open, with one field to write in. The
/// manager's own chat takes its place when the user asks for it.
@MainActor
final class OverviewTab: TabContent {
    let uri: String
    var view: NSView { page }
    let title = String(localized: "Agents Overview")
    let icon: NSImage? = .symbol("rectangle.3.group")
    private let app: AppModel
    let field = OverviewField(), place = OverviewPlace()
    private let page: OverviewPageHost
    /// The manager's chat, while it is shown.
    var pane: ManagerPane? { place.pane?.window == nil ? nil : place.pane }

    init(uri: String, app: AppModel) {
        self.uri = uri
        self.app = app
        page = OverviewPageHost(OverviewView(app: app, place: place, field: field), place: place)
        field.onSend = { [place, field] in
            place.send(app, on: field.page)
            // Typed and sent in one go, nothing else tells it.
            field.said = place.drafts[field.page.key]?.said ?? Said()
        }
        field.onChange = { [place, field] in place.keep(field.said, on: field.page) }
        field.onBlank = { [page] in page.answer() }
        field.onClick = { [place] in place.stay() }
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
        // What the user went to takes the keyboard, so ↩ and Esc are for it.
        track(owner: self) { [place] in
            place.steps
        } changed: { [weak self] _ in
            self?.follow()
        }
    }

    func zoomContent(by step: Double?) -> Bool { pane?.session.zoomContent(by: step) == true }

    /// Whether it's talked to from the Mac too, and not only from a phone.
    static func talksHere(_ app: AppModel) -> Bool { app.settings[SettingKeys.overviewTalk] == "everywhere" }

    /// The keyboard goes to the chat while it is shown, or else to the field.
    func focus() {
        // Asked for again right after it was left, the chat was never seen to be gone.
        if app.workbench.chatOnPage != nil, place.page != .chat { place.show(.chat) }
        if place.page == .chat {
            place.wantsChat = true
            pane?.takeFocus()
        } else {
            place.rest()
            if canType { field.focus() } else { page.focus() }
        }
    }
    /// Whether what is open has the field, or will once it is drawn.
    private var canType: Bool {
        let open = place.page == .desk ? place.now(OverviewNeed.all(app), app) : place.page
        return open.isTalk && (open != .manager || Self.talksHere(app))
    }
    /// What the user went to takes the keyboard: its field, or the page where it has none.
    private func follow() {
        guard canType, let first = page.window?.firstResponder, (first as? NSTextView)?.isEditable != true,
            first === page.window || (first as? NSView)?.isDescendant(of: page) == true
        else { return page.follow() }
        field.focus()
    }

    /// The chat goes from the page once another agent is picked to answer; one at work or with a question open is
    /// finished first.
    private func answers(_ agent: String) {
        guard let chat = app.workbench.chatOnPage.flatMap(app.session), chat.agent != agent,
            ![.working, .waiting].contains(chat.status)
        else { return }
        app.workbench.chatOnPage = nil
    }
}
