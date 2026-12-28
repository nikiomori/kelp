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
            corner.padding(.vertical, Metrics.gapWide)
        }
    }
}

/// The corner over a terminal. It is as large as what it shows, so the clicks beside that go to the terminal.
struct TerminalCorner: View {
    @MainActor @Observable final class Room { var size = CGSize.zero }
    let app: AppModel, session: String, room: Room
    var body: some View {
        if let corner = app.extensions.all.chatCorner?(session, room.size) {
            // What grows does so from this corner: larger than its view, as it is until that follows, it would stand
            // about the middle.
            corner.padding(Metrics.gapWide)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topTrailing)
        }
    }
}

extension PaneView {
    /// The corner comes with the first thing it shows: SwiftUI worked out each terminal's empty one again at every
    /// switch of workspace.
    func followCorner() {
        let id = sessionId, room = cornerRoom
        track(owner: self) { [app] in
            app.extensions.all.chatCorner?(id, room.size) != nil
        } changed: { [weak self] shows in
            if shows, self?.corner == nil { self?.buildCorner() }
        }
    }
    private func buildCorner() {
        let view = NSHostingView(rootView: TerminalCorner(app: app, session: sessionId, room: cornerRoom))
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isHidden = chat != nil   // the chat has its own
        addSubview(view, positioned: .above, relativeTo: lines)   // under the cards, whichever came first
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: lines.bottomAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        corner = view
    }

    /// The pane was given another size.
    func roomChanged() { if cornerRoom.size != frame.size { cornerRoom.size = frame.size } }
}
