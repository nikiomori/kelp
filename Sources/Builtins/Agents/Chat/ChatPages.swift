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

/// A page the agent made, drawn as wide as the chat's words, with its name under it. After a click on it the page works
/// in its place. A click on the name opens it, as on a page's row.
struct ChatPageCard: View {
    let page: SessionConversation.Page, model: ChatModel
    @State private var sight = ListedPages.Sight.still
    /// The page as it was before the agent began on it again: its picture doesn't change with every save.
    @State private var settled: ArtifactItem?

    var body: some View {
        if sight == .missing {
            ChatPageRow(page: page, now: false, model: model)
        } else {
            VStack(alignment: .leading, spacing: Metrics.gapTight) {
                model.pages?.view(settled ?? page.item, workspace, $sight).overlay { if sight == .still { menu } }
                HStack(spacing: 0) {
                    Button(action: open) {
                        HStack(spacing: Metrics.gapWide) {
                            Image(systemName: "macwindow").font(.symbol(Metrics.iconSmall))
                            Text(verbatim: page.item.title).fontWeight(.medium).foregroundStyle(.primary)
                                .lineLimit(1).truncationMode(.middle)
                            Text(verbatim: sight == .live ? String(localized: "Esc leaves it") : Self.edited)
                                .fixedSize()
                        }
                    }
                    .overlay { menu }.help(page.item.target)
                    Spacer(minLength: Metrics.gapWide)
                    if sight == .live {
                        Button(action: open) { Text("Open").fontWeight(.medium).foregroundStyle(.primary) }
                    }
                }
                .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .onChange(of: page.item, initial: true) { _, item in
                if settled == nil || !model.isAtWork(on: item.target) { settled = item }
            }
        }
    }

    static var edited: String { String(localized: "Edited (a page)", defaultValue: "Edited") }
    private var workspace: String? { model.session?.worktreeId }
    private var menu: some View { RightClick { model.pages?.menu(page.item, workspace) } }
    private func open() { model.pages?.open(page.item, workspace) }
}

extension ChatModel {
    /// The run of tools each page is drawn at, by what opens the page: the last that changed it. While the agent works
    /// on a page it stays where it was, and what happens to it now is a line (`ChatPageRow`).
    var drawnPages: [String: String] { ChatPages.places(turns, isOn: isOn, now: session?.page?.target) }

    /// Whether the agent works on the page now: its hook said so, or this turn changed it and it isn't drawn there yet.
    func isAtWork(on page: String) -> Bool {
        let last = ChatPages.places(turns, isOn: false, now: nil)[page]
        return isOn && session?.page?.target == page || drawnPages[page] != last
    }
}

enum ChatPages {
    /// `now` is the page the agent works on in a turn that is on. Until its hook has said which, and with an agent that
    /// has none, that may be any the turn changed.
    static func places(_ turns: [SessionConversation.Turn], isOn: Bool, now: String?) -> [String: String] {
        let asked = turns.lastIndex { $0.role == .user && $0.amid != true } ?? 0
        var places: [String: String] = [:]
        for (index, turn) in turns.enumerated() {
            for page in turn.pages ?? [] where page.doing == .editing && page.item.url == nil {
                let target = page.item.target
                if index < asked || !isOn || target != now ?? target { places[target] = turn.id }
            }
        }
        return places
    }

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
