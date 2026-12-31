import Core
import DesignKit
import KelpKit
import SwiftUI

/// Over the field of a chat whose goal's task was merged, and which the user wrote in or had open: that it is finished,
/// and the two ways from here. Close Chat puts it away with its workspace, as Kelp does with a chat the user never
/// stepped into.
struct ChatFinished: View {
    let model: ChatModel

    var body: some View {
        let app = model.app
        if let session = model.session, let at = session.finishedAt, let place = app.worktree(session.worktreeId) {
            HStack(spacing: Metrics.gapWide) {
                Image(systemName: "checkmark").font(.symbol()).foregroundStyle(Color.textGreen)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text("In \(app.repo(place.repoId)?.baseBranch ?? "main")")
                        .font(.chat(TextSize.body, weight: .semibold))
                    Text("Finished, \(LimitStop.clock(at))").font(.chat(TextSize.caption)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: Metrics.gapWide)
                Button("Keep Open") { Task { await app.call(SessionKeep(id: session.id)) } }
                    .buttonStyle(PointerButtonStyle()).font(.chat(TextSize.row))
                Button("Close Chat") { WorkspaceActions(app).archive(place) }.buttonStyle(BarButtonStyle())
            }
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gap)
            .background(
                Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
        }
    }
}
