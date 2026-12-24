import Core
import DesignKit
import Foundation
import WorkbenchKit

/// What a subagent at work is shown with, on its agent's card and in the chat. Its last step is known while someone
/// watches `.subagents`.
@MainActor
package struct SubagentWork {
    let run: Subagent, session: String, app: AppModel
    package init(_ run: Subagent, of session: String, in app: AppModel) {
        self.run = run
        self.session = session
        self.app = app
    }
    /// How long a transcript stands still before its row says so, which catches a long command or a subagent that
    /// hangs.
    private static let quietAfter: TimeInterval = 300
    private var last: SessionSubagentSteps.Last? { app.latest(SubagentsEvent.self, session)?.steps[run.id] }

    package var task: String { run.task ?? last?.task ?? run.title }

    /// What it did last: in a built-in's words, not the command that did it (for a page, its last step there), or else
    /// in `words`.
    package func step(_ words: (SubagentStep) -> String) -> String? {
        guard let last else { return nil }
        let steps = app.extensions.all.subagentSteps
        if let said = steps.lazy.compactMap({ $0(session, run.id, last.step.detail) }).first { return said }
        let text = words(last.step), quiet = Date().timeIntervalSince(last.touched)
        return quiet < Self.quietAfter ? text : String(localized: "\(text) · quiet for \(shortSpan(quiet))")
    }

    /// Opens its journal. nil when its agent keeps none.
    package var open: (@MainActor () -> Void)? {
        guard let agent = app.session(session), app.catalog.manifest(agent.agent)?.transcript == .claude else {
            return nil
        }
        let uri = TabURI.subagent(session: session, id: run.id), app = app
        return { app.workbench.open(uri, workspace: agent.worktreeId) }
    }
}
