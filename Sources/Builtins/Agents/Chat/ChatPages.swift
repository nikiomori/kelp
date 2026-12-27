import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// An artifact page the agent used: its title and what is done there. A click opens it.
struct ChatPageRow: View {
    let page: SessionConversation.Page, now: Bool, model: ChatModel

    var body: some View {
        Button {
            model.pages?.open(page.item, model.session?.worktreeId)
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Text(verbatim: page.item.title).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                Text(verbatim: Self.words(page.doing, now: now)).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
            }
            .font(.ui(TextSize.row))
        }
        .buttonStyle(PointerButtonStyle())
        .padding(.horizontal, -Metrics.gapTight)
        .overlay { RightClick { model.pages?.menu(page.item, model.session?.worktreeId) } }
        .help(page.item.target)
    }

    static func words(_ doing: SessionPage.Doing, now: Bool) -> String {
        switch (doing, now) {
        case (.editing, true): String(localized: "Editing now")
        case (.editing, false): String(localized: "page", comment: "After the name of a page an agent made")
        case (.reading, true): String(localized: "Reading now")
        case (.reading, false): String(localized: "Read")
        case (.answering, true): String(localized: "Answering comments now")
        case (.answering, false): String(localized: "Answered comments")
        }
    }
}

enum ChatPages {
    /// The files a run changed, without the pages on this Mac, which have a row of their own.
    static func files(of turn: SessionConversation.Turn, path: (String) -> String) -> [SessionTurn.Turn.File] {
        let pages = Set((turn.pages ?? []).map(\.item.target))
        return (turn.files ?? []).filter { !pages.contains(path($0.path)) }
    }
}

/// Opens an AppKit menu on a right-click and lets every other click through.
private struct RightClick: NSViewRepresentable {
    let menu: @MainActor () -> NSMenu?
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.make = menu }

    final class Catcher: NSView {
        var make: (@MainActor () -> NSMenu?)?
        override func menu(for event: NSEvent) -> NSMenu? { make?() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let event = NSApp.currentEvent
            let right =
                event?.type == .rightMouseDown
                || event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true
            return right ? super.hitTest(point) : nil
        }
    }
}
