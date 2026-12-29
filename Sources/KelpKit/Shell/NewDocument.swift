import Core
import Foundation
import WorkbenchKit

/// A document a built-in wrote for the user to read, which is no file yet: a chat as Markdown. It opens in an untitled
/// tab under its name, and its text waits in the store until the tab is closed or saved, so it is there after a launch
/// too.
@MainActor
package enum NewDocument {
    private static let prefix = "document."

    package static func text(_ uri: String, _ app: AppModel) -> String? { app.uiState[prefix + uri]?.string }

    package static func forget(_ uri: String, _ app: AppModel) {
        guard text(uri, app) != nil else { return }
        app.uiState[prefix + uri] = nil
    }

    /// Opens `text` as "`name`.md" beside the chat it is of, wherever the user is meanwhile.
    package static func open(_ text: String, named name: String, besideChat session: String, in app: AppModel) {
        guard let workspace = app.session(session)?.worktreeId ?? app.workbench.workspaceId else { return }
        tidy(app)
        let uri = free(name, app.uiState.all(prefix: prefix).keys.map { String($0.dropFirst(prefix.count)) })
        app.uiState[prefix + uri] = .string(text)
        _ = app.workbench.openBeside(uri, in: workspace)
    }

    /// Forgets the texts of tabs that went without closing, as with a workspace that was removed.
    private static func tidy(_ app: AppModel) {
        let open = Set(app.worktrees.flatMap { app.workbench.layouts[$0.id].allTabs.map(\.uri) })
        for key in app.uiState.all(prefix: prefix).keys where !open.contains(String(key.dropFirst(prefix.count))) {
            app.uiState[key] = nil
        }
    }

    /// `name` without what a file's name can't have, and with a number when a document has it already.
    static func free(_ name: String, _ taken: [String]) -> String {
        let name = String(name.filter { !"/:\\\n\r".contains($0) }.prefix(60)).trimmingCharacters(in: .whitespaces)
        let named = (1...).lazy.map { "untitled:\(name.isEmpty ? "Chat" : name)\($0 == 1 ? "" : " \($0)").md" }
        return named.first { !taken.contains($0) } ?? "untitled:Chat.md"
    }
}
