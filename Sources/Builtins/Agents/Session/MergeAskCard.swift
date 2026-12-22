import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Over the bottom of Agents Overview's conversation while Kelp asks whether to merge a pull request (`MergeAsk`), as a
/// database change is asked over its agent's (`DatabaseAskCard`): the pull request, how it lands, its checks, Deny and
/// Merge. The conversation shown as a chat asks it in the chat (`AskCard`); closed, the page's row does (`AskRow`).
struct MergeAskCard: View {
    let app: AppModel, id: String

    /// The card as wide as the pane it is over: only its height is its own, or the terminal would shrink to its words.
    static func over(_ app: AppModel, _ id: String) -> NSView {
        let view = NSHostingView(rootView: Self(app: app, id: id).frame(maxWidth: .infinity))
        view.sizingOptions = .intrinsicContentSize
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return view
    }

    var body: some View {
        if let session = app.session(id), session.asksPermission, let merge = MergeAsk(session.summary) {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                Text("Merge this pull request?").font(.ui(TextSize.body, weight: .semibold))
                Text(verbatim: StripModel.detail(merge)).font(.uiMono(TextSize.row))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
                    .frame(maxWidth: .infinity, alignment: .leading).groupCard()
                Text(verbatim: StripModel.checks(merge)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                HStack(spacing: Metrics.gapWide) {   // neither takes Return: the terminal does
                    Spacer(minLength: 0)
                    Button(String(localized: "Deny")) { answer("deny", session.summary) }
                    Button(String(localized: "Merge")) { answer("allow", session.summary) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(Metrics.inset)
            .floatingCard()
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
                    .strokeBorder(Color(nsColor: .needsYou), lineWidth: Metrics.hairline))
        }
    }

    private func answer(_ action: String, _ question: String) {
        Notifications.answer(app, id, action, question: question, run: MergeAsk.run(question))
    }
}
