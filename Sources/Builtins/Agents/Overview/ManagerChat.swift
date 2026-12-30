import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// The chat with the agent that manages the goals, on the stage: the conversation, at its end the tasks it made of the
/// user's words (`NewTasks`), and the field to write to it.
struct ManagerChat: View {
    let stage: Stage, chat: Session
    private var views: ChatViews { ChatViews(app: stage.app) }

    var body: some View {
        VStack(spacing: 0) {
            // Something only the terminal can show turns the chat to it, and "Chat" turns it back.
            let turned = ChatViews.draws(chat) && !views.isChat(chat)
            StageHead(
                app: stage.app, agent: chat.agent, words: String(localized: "Chat with the manager"),
                chat: turned ? { [place = stage.place] in place.pane?.session.pane.chooseChat(true) } : nil,
                back: (String(localized: "Close"), close)
            )
            .padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.inset)
            Host(chat: chat, app: stage.app, place: stage.place).id(chat.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The chat goes, and the tasks waiting in it stay under Needs You.
    private func close() {
        stage.desk.needs.filter(\.isNewTasks).forEach(stage.place.putOff)
        if !stage.place.back() { stage.place.went() }
    }

    private struct Host: NSViewRepresentable {
        let chat: Session, app: AppModel, place: OverviewPlace
        func makeNSView(context: Context) -> NSView {
            let pane = ManagerPane(chat, app: app, place: place)
            place.pane = pane
            return pane ?? NSView()
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

/// The manager's chat as the stage holds it. It opens as a conversation, because that is where its tasks are.
@MainActor
final class ManagerPane: NSView {
    let session: SessionTab
    private let place: OverviewPlace

    init?(_ chat: Session, app: AppModel, place: OverviewPlace) {
        if ChatViews.draws(chat) { ChatViews(app: app).keep(chat.id, chat: true) }
        guard let session = SessionTab(uri: TabURI.session(chat.id), app: app) else { return nil }
        (self.session, self.place) = (session, place)
        super.init(frame: .zero)
        session.pane.onClose = { [app, place] _ in
            app.workbench.chatOnPage = nil
            place.back()
        }
        session.pane.onRestart = { pane in
            Task {
                guard let again = await app.call(SessionRestart(id: pane.sessionId)) else { return }
                app.upsert(again)
                app.workbench.chatOnPage = again.id
            }
        }
        pin(session.view)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, place.wantsChat { takeFocus() }
    }
    /// Types in it, at once or as soon as the stage shows it.
    func takeFocus() {
        guard window != nil else { return }
        place.wantsChat = false
        session.focus()
    }
}
