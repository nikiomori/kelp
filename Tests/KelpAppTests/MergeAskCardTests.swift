import AppKit
import Core
import SwiftUI
import Testing

@testable import BuiltinAgents
@testable import KelpKit

/// The card over Agents Overview's conversation comes for a merge alone: its other questions are the agent's own, and
/// answered in its terminal.
@MainActor @Test func aMergeIsAskedOverOverviewsConversation() {
    let app = AppModel()
    func height(_ status: AgentStatus, _ summary: String) -> CGFloat {
        var chat = Session(id: "ov", cwd: "/", command: "demo")
        (chat.status, chat.summary) = (status, summary)
        app.sessions = [chat]
        return NSHostingView(rootView: MergeAskCard(app: app, id: "ov").frame(width: 300)).fittingSize.height
    }
    let question = "Allow merging webshop #8 Order emails → main (squash, no checks)?"
    #expect(height(.waiting, question) > 80)
    #expect(height(.working, question) == 0)
    #expect(height(.waiting, "Allow npm test?") == 0)

    // It leaves the pane its width, asking or not.
    for summary in [question, ""] {
        _ = height(.waiting, summary)
        let pane = NSView(), card = MergeAskCard.over(app, "ov"), column = NSStackView(views: [pane])
        card.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(card)
        column.orientation = .vertical
        column.alignment = .width
        column.frame.size = NSSize(width: 400, height: 500)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])
        column.layoutSubtreeIfNeeded()
        #expect(pane.frame.width == 400, "\(summary)")
    }
}
