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
            .font(.chat(TextSize.row))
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
        case (.reading, false):
            String(localized: "Read (a page)", defaultValue: "Read", comment: "After the name of a page an agent read")
        case (.answering, true): String(localized: "Answering comments now")
        case (.answering, false): String(localized: "Answered comments")
        }
    }
}

/// A page the agent made, drawn as wide as the chat's words, with its name under it. After a click on it the page works
/// in its place. A click on the name opens it, as on a page's row.
struct ChatPageCard: View {
    let page: SessionConversation.Page, model: ChatModel
    @State private var sight = ListedPages.Sight.empty

    var body: some View {
        if sight == .missing {
            ChatPageRow(page: page, now: false, model: model)
        } else {
            VStack(alignment: .leading, spacing: Metrics.gapTight) {
                model.pages?.view(page.item, workspace, place?.rests != false, seen)
                    .overlay { if sight != .live { menu } }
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
                .buttonStyle(PointerButtonStyle(flush: true)).font(.chat(TextSize.row)).foregroundStyle(.secondary)
            }
            .onChange(of: sight) { model.stoodPages[page.item.target] = place?.run }
        }
    }

    private var place: ChatPages.Place? { model.drawnPages[page.item.target] }
    /// The chat is told of a click into the page, and of the way out of it, as they happen: a click into the next page
    /// leaves this one first.
    private var seen: Binding<ListedPages.Sight> {
        Binding {
            sight
        } set: {
            if $0 == .live || sight == .live { model.works(inPage: $0 == .live) }
            sight = $0
        }
    }

    static var edited: String { String(localized: "Edited (a page)", defaultValue: "Edited") }
    private var workspace: String? { model.session?.worktreeId }
    private var menu: some View { RightClick { model.pages?.menu(page.item, workspace) } }
    private func open() { model.pages?.open(page.item, workspace) }
}

extension ChatModel {
    /// What opens the artifact page the agent works on now. nil while it works on none.
    var pageNow: String? { working ? session?.page?.target : nil }
    /// What the rows of the pages it used do.
    var pages: ListedPages? { app.extensions.all.pages }

    /// Where each page is drawn, by what opens the page. What happens to one the agent works on is a line
    /// (`ChatPageRow`).
    var drawnPages: [String: ChatPages.Place] {
        // What its hook said is kept after its turn, while the agent waits for a command of its own.
        let over = turns.last { $0.over == true }?.ended ?? .distantPast
        let now = session?.page.flatMap { $0.at > over ? $0 : nil }
        return ChatPages.places(turns, isOn: isOn || !isOver, now: now, stood: stoodPages)
    }

    /// The pages stay where they are drawn now until the user is back at the chat's end (`leftPages`).
    func keepPages() { leftPages.merge(drawnPages.compactMapValues(\.run)) { left, _ in left } }

    /// The user goes into a page, or leaves it. Nothing moves or takes away the page they are in.
    func works(inPage isIn: Bool) {
        (isInPage, holds) = (isIn, isIn)
        if isIn { keepPages() }
    }
}

enum ChatPages {
    /// The run of tools a page is drawn at, the last that changed it. One the agent works on isn't at rest: it stays
    /// where its picture stood before, and without one it isn't drawn.
    struct Place: Equatable { var run: String?, rests = true }

    /// `now` is the page the agent works on in a turn that is on. Until its hook has said which, and with an agent that
    /// has none, that may be any the turn changed. An agent that goes on by itself after an answer works on all it
    /// changed since: once it is done they have another place (`ChatItem.all`).
    static func places(
        _ turns: [SessionConversation.Turn], isOn: Bool, now: SessionPage?, stood: [String: String]
    ) -> [String: Place] {
        let began = turns.lastIndex { $0.role == .user && $0.amid != true || $0.over == true }
        let goesOn = began.map { turns[$0].over == true } == true
        var places: [String: Place] = [:]
        for (index, turn) in turns.enumerated() {
            for page in turn.pages ?? [] where page.doing == .editing && page.item.url == nil {
                let target = page.item.target, isNow = now?.target == target
                let works = index < (began ?? 0) ? isNow && now?.doing == .editing : goesOn || now == nil || isNow
                places[target] = isOn && works ? .init(run: stood[target], rests: false) : .init(run: turn.id)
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
