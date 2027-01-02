import Core
import DesignKit
import Foundation
import WorkbenchKit

/// What a subagent at work is shown with, on its agent's card and in the chat. Its last step is known while someone
/// watches `.subagents`.
@MainActor
package struct SubagentWork {
    package let run: Subagent
    let session: String, app: AppModel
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
        guard let agent = app.session(session), Self.isKept(by: agent, in: app) else { return nil }
        return { Self.open(run.id, of: session, in: app) }
    }

    /// Whether what the subagents on `agent`'s row do can be read, step by step.
    @_spi(Window) public static func isKept(by agent: Session, in app: AppModel) -> Bool {
        app.catalog.manifest(agent.agent)?.transcript == .claude
            || [Session.codexAgent, "opencode", "kilo", "grok", "qwen", "crush"].contains(agent.agent)
    }

    package static func open(_ id: String, of session: String, in app: AppModel, split: SplitDirection? = nil) {
        app.workbench.open(
            TabURI.subagent(session: session, id: id), split: split, workspace: app.session(session)?.worktreeId)
    }
}
