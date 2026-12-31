import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// An agent or terminal session as a tab (libghostty via PaneView; the daemon keeps the process).
@MainActor
final class SessionTab: SwitchingTab {
    let sessionId: String
    let app: AppModel
    let pane: PaneView
    private var chatSwitch: ChatSwitch?
    var control: TabControl? { chatSwitch?.control }
    var isOther: Bool {
        get { pane.isOther }
        set { pane.isOther = newValue }
    }
    var isChat: Bool { session?.isChat == true }
    var uri: String { TabURI.session(sessionId) }
    var view: NSView { pane }

    /// The tab of the session `id`, if it has one. Its pane is made only when `makes`.
    static func of(_ id: String, in app: AppModel, makes: Bool = false) -> SessionTab? {
        let workspace = app.session(id)?.worktreeId ?? ""
        let tab = app.workbench.loadedTabs(workspace)?.first { $0.uri == TabURI.session(id) }
        return tab.flatMap { app.workbench.content($0, in: workspace, makes: makes) as? SessionTab }
    }

    init?(uri: String, app: AppModel) {
        let sid = TabURI.body(uri)
        guard let session = app.session(sid) else { return nil }
        sessionId = sid
        self.app = app
        pane = PaneView(session: session, app: app)
        pane.onRestart = { p in AgentActions(app).restart(p.sessionId) }
        if ChatViews.draws(session), session.bot == nil {
            let made = ChatSwitch(pane: pane)
            chatSwitch = made
            ChatViews(app: app).keep(sid, chat: pane.chat != nil)
        }
        pane.onClose = { p in app.workbench.closeTab(uri: TabURI.session(p.sessionId)) }
        // A terminal left with `exit` (code 0) while its tab is open closes, as Terminal's does; an agent, a failed
        // command or a tab opened onto an ended session keeps its output and the Restart / Close bar.
        var running = session.status != .exited
        track(owner: self) { [app] in
            app.session(sid)
        } changed: { [weak self] session in
            guard let self, let session else { return }
            pane.update(session)
            if running, session.status == .exited, session.isTerminal, session.exitCode == 0 {
                app.workbench.closeTab(uri: uri)
            }
            running = session.status != .exited
        }
    }

    private var session: Session? { app.session(sessionId) }
    var title: String {
        session.map(app.catalog.displayName) ?? String(localized: "Session")
    }
    var icon: NSImage? { app.catalog.icon(session?.agent) }
    var badge: TabBadge? { .of(session, meter: app.latest(ContextEvent.self, sessionId)?.shown) }
    /// The grid of a pane on screen only, because a hidden pane's grid is from whatever size it last had.
    var terminalGrid: (cols: Int, rows: Int)? { pane.window == nil ? nil : pane.gridSize }
    /// None for a running agent: its tab has the sidebar's card under the pointer. The words here change with each step
    /// of an agent, and a tab that changed is set anew, all of it.
    var toolTip: String? {
        guard let session, session.isTerminal || session.status == .exited else { return nil }
        return "\(title) — \(session.statusWords)" + (session.says(app.asks).map { "\n\($0)" } ?? "")
    }
    func focus() { pane.focus() }
    func zoomContent(by step: Double?) -> Bool {
        if pane.chat != nil { ChatText.zoom(by: step, app) }
        return pane.chat != nil
    }
    func sendSelectionToAgent() -> Bool { pane.sendSelectionToAgent() }

    /// The session goes on out of sight for a minute and a banner offers Undo (`AgentActions.hold`). Only an agent in
    /// the middle of a turn asks first, because its turn stops and Undo doesn't bring it back; a terminal's program
    /// runs on.
    func close() async -> Bool { await Self.close(app, session: sessionId) }

    /// Adds the session's items to the tab's context menu.
    static func menu(
        _ app: AppModel, _ menu: NSMenu, uri: String, workspace: String,
        openBeside: @escaping @MainActor (String) -> Void
    ) {
        let sid = TabURI.body(uri)
        AgentActions(app).addSessionItems(to: menu, sid) {
            app.workbench.lastSession = sid
            openBeside(TabURI.diff(workspace, source: .turn))
        }
    }

    /// Closes a session's tab, also one that was never built, because EditorArea closes those without making them.
    /// An ended session's tab just closes.
    /// A bot isn't stopped: its own chat stays with it, and a job's goes on in OpenBot.
    static func close(_ app: AppModel, session sid: String) async -> Bool {
        if app.session(sid)?.isBotChat == true { return true }
        // Tabs closing together asked once for all of them (`EditorArea.closeTogether`).
        if let asking = app.session(sid), asking.stopsWhenClosed, !app.workbench.closingTogether.contains(sid) {
            let question = String(localized: "Stop “\(app.catalog.displayName(asking))” and close it?")
            let detail = String(
                localized:
                    "It’s in the middle of a turn. Closing stops the turn. Undo brings back the chat, not the turn.")
            guard
                await confirm(question, detail: detail, action: String(localized: "Stop and Close"), destructive: true)
            else { return false }
        }
        guard let session = app.session(sid), session.status != .exited else {
            Task { await app.call(SessionKill(id: sid)) }   // a remote one's tmux session may still be there
            return true
        }
        // The program in a terminal's foreground. When the daemon doesn't answer within 2 s, nothing ran.
        let program = session.isTerminal ? await app.quiet(SessionBusy(id: sid), timeout: 2) ?? nil : nil
        guard await AgentActions(app).hold(sid) else {
            Task { await app.call(SessionKill(id: sid)) }
            return true
        }
        guard !app.workbench.closingTogether.contains(sid) else { return true }   // one banner says it for all
        let name = app.catalog.displayName(session)
        let text =
            session.stopsWhenClosed
            ? String(localized: "Closed “\(name)”. Its turn stopped.")
            : session.isMidTurn
                ? String(localized: "Closed “\(name)”. It goes on in OpenBot.")
                : program != nil || session.customCommand != nil
                    ? String(localized: "Closed “\(name)”. It runs on for a minute.")
                    : String(localized: "Closed “\(name)”.")
        Banner.show(
            text, action: (String(localized: "Undo"), { app.workbench.undoClose(session: sid) }),
            while: { app.workbench.areClosed([TabURI.session(sid)]) })
        return true
    }
}
