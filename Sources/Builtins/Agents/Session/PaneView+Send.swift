// A terminal's selection handed to an agent: a shell's build error, or one agent's output to another, or a line of an
// agent's reply quoted back to it.
import AppKit
import Core
import DesignKit
import KelpKit

extension PaneView {
    /// Adds Send Selection to Agent, with its key, when there is a selection; in an agent's own pane Quote in Reply
    /// comes first. A shell's pane has no reply to quote.
    func addSend(to menu: NSMenu, selection: String?) {
        guard selection?.isEmpty == false else { return }
        if app.session(sessionId)?.isAgent == true {
            let quote = menu.add(String(localized: "Quote in Reply")) { [weak self] in self?.quoteInReply() }
            app.extensions.showKey("terminal.quoteInReply", on: quote)
        }
        let send = menu.add(String(localized: "Send Selection to Agent")) { [weak self] in
            self?.sendSelectionToAgent()
        }
        app.extensions.showKey("editor.sendToAgent", on: send)
    }

    /// Types the selection into an agent's prompt without sending it: another agent's, never this session's own, which
    /// is the one the user was last with. Returns false when nothing is selected.
    @discardableResult func sendSelectionToAgent() -> Bool {
        guard let text = ghostty?.selection, !text.isEmpty else { return false }
        FileActions(app).sendToAgent(text: text, except: sessionId)
        return true
    }

    /// Quote in Reply: types the selection into this agent's own prompt as a quote, "> " before each line, then a new
    /// line for the answer. Nothing is sent. Returns false when nothing is selected.
    @discardableResult func quoteInReply() -> Bool {
        guard let text = ghostty?.selection, !text.isEmpty else { return false }
        let app = app, id = sessionId
        Task { await app.call(SessionSend(id: id, text: Self.quoted(text), enter: false)) }
        focus()
        return true
    }

    /// The selection as Quote in Reply types it: each line after "> ", and a new line to go on below.
    nonisolated static func quoted(_ text: String) -> String {
        text.trimmingCharacters(in: .newlines).split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> " + $0 }.joined(separator: "\n") + "\n"
    }
}
