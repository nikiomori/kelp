import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// An artifact page the agent used: its title and what was done there. A click opens it.
struct ChatPageRow: View {
    let page: SessionConversation.Page, now: Bool, model: ChatModel
    @State private var pointed = false

    var body: some View {
        Button {
            model.pages?.open(page.item, model.session?.worktreeId)
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Image(systemName: "macwindow").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
                    .frame(width: Metrics.iconSlot)
                Text(verbatim: page.item.title).font(.ui(TextSize.row, weight: .medium)).lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: Self.words(page.doing, now: now)).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
                if pointed { Text("Open").font(.ui(TextSize.row, weight: .medium)) }
            }
            .font(.ui(TextSize.row)).padding(.horizontal, Metrics.gapWide)
            .frame(minHeight: TextSize.of(Metrics.rowSection))
            .background(
                Color(nsColor: pointed ? .fillRest : .clear),
                in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .padding(.horizontal, -Metrics.gapWide)
        .onHover { pointed = $0 }
        .overlay { RightClick { model.pages?.menu(page.item, model.session?.worktreeId) } }
        .help(page.item.target)
    }

    static func words(_ doing: SessionPage.Doing, now: Bool) -> String {
        switch (doing, now) {
        case (.editing, true): String(localized: "Editing now")
        case (.editing, false): String(localized: "Edited")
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
