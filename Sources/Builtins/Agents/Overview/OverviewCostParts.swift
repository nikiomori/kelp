import AppKit
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// An agent's logo in a line of text.
struct AgentLogo: View {
    let app: AppModel, agent: String
    var side = Metrics.markMenu
    var body: some View {
        let side = TextSize.of(side)
        if let icon = app.catalog.icon(agent, size: side) {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: side, height: side).accessibilityHidden(true)
        }
    }
}

extension OverviewTask {
    /// Opens its pull request, or the chat that did most of it.
    @MainActor func open(_ app: AppModel) {
        if let pr, let repo {
            app.workbench.open(TabURI.pullRequest(repo: repo, number: pr.number), project: repo)
        } else if let session = chats.lazy.compactMap(\.session).first(where: { app.session($0) != nil }) {
            app.workbench.focus(session: session)
        } else {
            NSSound.beep()
        }
    }
}
