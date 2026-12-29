import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Over the bottom of Agents Overview's conversation while Kelp asks for something of the user's (`OverviewAsk`: a
/// merge, failed checks run again, a chat stopped, a workspace archived), as a database change is asked over its
/// agent's (`DatabaseAskCard`): what it is about, what a yes means, Deny and the button that does it. The conversation
/// shown as a chat asks it in the chat (`AskCard`). The page's stage asks it too (`ChatAsks`), as the pane may be
/// closed.
struct OverviewAskCard: View {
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
        if let session = app.session(id), session.asksPermission, let ask = OverviewAsk(session.summary) {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                Text(verbatim: ask.title).font(.ui(TextSize.body, weight: .semibold))
                Text(verbatim: ask.detail).font(.uiMono(TextSize.row))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
                    .frame(maxWidth: .infinity, alignment: .leading).groupCard()
                if let note = Self.note(ask) {
                    Text(verbatim: note).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
                HStack(spacing: Metrics.gapWide) {   // neither takes Return: the terminal does
                    Spacer(minLength: 0)
                    Button(String(localized: "Deny")) { answer("deny", ask) }
                    Button(ask.button) { answer("allow", ask) }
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

    /// A merge's checks stand alone here, not as the title's second sentence.
    private static func note(_ ask: OverviewAsk) -> String? {
        if case .merge(let merge) = ask { OverviewAsk.checks(merge) } else { ask.note }
    }

    private func answer(_ action: String, _ ask: OverviewAsk) {
        Notifications.answer(app, id, action, question: ask.question, run: ask.run)
    }
}
