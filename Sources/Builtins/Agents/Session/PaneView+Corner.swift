import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// What floats in the corner of a chat (`ShellContributions.chatCorner`): in the chat view over the message field, at
/// its right edge; on a terminal at the top, over its oldest lines.
struct ChatCorner: View {
    let app: AppModel, session: String, room: CGSize
    var body: some View {
        if let corner = app.extensions.all.chatCorner?(session, room) {
            corner.padding(.horizontal, Metrics.chatInset).padding(.vertical, Metrics.gapWide)
                .frame(maxWidth: ChatView.column + 2 * Metrics.chatInset, alignment: .trailing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

/// The corner over a terminal. It is as large as what it shows, so the clicks beside that go to the terminal.
struct TerminalCorner: View {
    @MainActor @Observable final class Room { var size = CGSize.zero }
    let app: AppModel, session: String, room: Room
    var body: some View {
        if let corner = app.extensions.all.chatCorner?(session, room.size) { corner.padding(Metrics.gapWide) }
    }
}

extension PaneView {
    func buildCorner() {
        let view = NSHostingView(rootView: TerminalCorner(app: app, session: sessionId, room: cornerRoom))
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: lines.bottomAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        corner = view
    }

    /// The pane was given another size.
    func roomChanged() { if cornerRoom.size != frame.size { cornerRoom.size = frame.size } }
}
