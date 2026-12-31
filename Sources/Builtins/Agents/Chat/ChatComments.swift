import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// The comments the user left on the changes, waiting in the field to go with the next message. A click shows them.
struct ChatComments: View {
    let model: ChatModel

    var body: some View {
        Button {
            model.showComments()
        } label: {
            HStack(spacing: Metrics.gap) {
                Image(systemName: "text.bubble").font(.symbol(Metrics.iconSmall))
                Text(verbatim: Self.words(model.comments)).lineLimit(1).truncationMode(.middle)
            }
            .font(.chat(TextSize.row)).padding(.horizontal, Metrics.gapWide).frame(height: Metrics.rowSection)
            .background(
                Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .help(String(localized: "They go with your message"))
    }

    /// "1 comment on theme.ts", or without the file when they are on several.
    static func words(_ comments: [DiffComment]) -> String {
        let files = Set(comments.map(\.file))
        guard files.count == 1, let file = files.first else { return String(localized: "\(comments.count) comments") }
        return String(localized: "\(comments.count) comments on \((file as NSString).lastPathComponent)")
    }
}

extension ChatModel {
    /// The user's comments on the changes here that wait to be sent. While the agent asks something, what is typed is
    /// its answer, so they wait on.
    var comments: [DiffComment] {
        guard asks == nil, beginning == nil, let workspace = session?.worktreeId else { return [] }
        return app.reviewComments.own(workspace)
    }

    func readComments() async {
        if let workspace = session?.worktreeId { await app.reviewComments.load(workspace, in: app) }
    }

    func showComments() {
        guard let workspace = session?.worktreeId else { return }
        _ = app.workbench.openBeside(TabURI.diff(workspace), in: workspace, of: id)
    }

    /// Sends the comments with `text` as one message.
    /// Limit: at once, also while the agent works, because a held message can't carry them.
    func sendWithComments(_ text: String) async -> Bool {
        guard let workspace = session?.worktreeId else { return false }
        let send = CommentSend(id: workspace, session: id, only: comments.map(\.id), text: text.isEmpty ? nil : text)
        guard await app.call(send) != nil else { return false }
        await readComments()
        return true
    }
}
