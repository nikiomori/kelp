// The page an agent works in, as a small live picture over its chat. It stands for the page until the user opens it
// beside the chat.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// The pages of a chat that stand small (`WorkspaceLayout.small`), and which of them the user put down to a name.
@MainActor
struct SmallPages {
    /// One tab of the chat's: what `AgentPages` knows of the page in it, which is nothing until the agent uses it again
    /// after a restart.
    struct Entry: Equatable {
        let tab: String, name: String
        var id: String?, page: AgentPages.Page?
        /// What the agent asks the user there.
        var question: String? {
            switch page?.holder {
            case .asked(let question): question
            case .away(let site): String(localized: "It went on to \(site): give it this site too?")
            case .agent, .user, nil: nil
            }
        }
        /// What stands under the picture. The question never gives way to the step.
        @MainActor func words(pointedAt: Bool) -> String {
            let step = pointedAt ? page?.steps.last.map { BrowserTab.sentence($0.text) } : nil
            return question ?? step ?? name
        }
        var usedAt: Date { page?.steps.last?.at ?? .distantPast }
    }
    let app: AppModel, session: String

    /// The page to show first, then the others: one that asks, then the one used last.
    var entries: [Entry] {
        let tabs = app.workbench.smallPages(of: session)
        guard !tabs.isEmpty else { return [] }
        let driven = Dictionary(grouping: AgentPages.of(app).pages.filter { !$0.value.coming }) { $0.value.tab }
        return tabs.map { tab in
            let address = TabURI.pageURL(tab.uri), place = AgentPageCard.place(address)
            let all = (driven[tab.id] ?? []).map { id, page in
                let title = page.title.isEmpty ? AgentPageCard.place(page.url) : page.title
                return Entry(tab: tab.id, name: title, id: id, page: page)
            }
            // A helper's page is in its chat's tab: the tab shows the one that calls more, as the marks do.
            return all.max(by: Self.isBefore)
                ?? Entry(tab: tab.id, name: place.isEmpty ? String(localized: "New Page") : place)
        }
        .sorted { Self.isBefore($1, $0) }
    }
    private static func isBefore(_ a: Entry, _ b: Entry) -> Bool {
        (a.question == nil ? 0 : 1, a.usedAt, a.tab) < (b.question == nil ? 0 : 1, b.usedAt, b.tab)
    }

    static let foldedKey = "browser.smallFolded"
    /// Whether the user put the chat's picture down to a name. It stays so for that chat.
    var isFolded: Bool {
        get { AgentPages.of(app).folds >= 0 && app.uiState.strings(Self.foldedKey).contains(session) }
        nonmutating set {
            let others = app.uiState.strings(Self.foldedKey).filter { $0 != session && app.session($0) != nil }
            app.uiState[Self.foldedKey] = .array((others + (newValue ? [session] : [])).map(JSONValue.string))
            AgentPages.of(app).folds += 1
        }
    }

    /// Whether a pane has room for the picture beside its words.
    static func fits(_ room: CGSize) -> Bool {
        room.width >= 2.5 * Metrics.smallPage.width && room.height >= 3 * Metrics.smallPage.height
    }

    /// Opens the page beside its chat, the keys in it.
    func open(_ entry: Entry) {
        guard let workspace = app.session(session)?.worktreeId else { return }
        app.workbench.showSmallPage(entry.tab, workspace: workspace)
        entry.id.flatMap(AgentPages.of(app).handle)?.bringForward()
    }

    /// The picture for the chat's corner; nil without a page to show.
    static func corner(_ session: String, _ room: CGSize, _ app: AppModel) -> AnyView? {
        let pages = SmallPages(app: app, session: session)
        guard let first = pages.entries.first else { return nil }
        return AnyView(SmallPageView(pages: pages, entry: first, others: pages.entries.count - 1, hasRoom: fits(room)))
    }
}

/// The picture is taken after each thing the agent does on the page, only while its chat is on screen. Under it is the
/// page's name, or the agent's question; under the pointer, its last step.
struct SmallPageView: View {
    let pages: SmallPages, entry: SmallPages.Entry, others: Int, hasRoom: Bool
    @State private var picture: BrowserTab.Picture?
    @State private var pictured: String?   // the page it is of
    @State private var hovering = false

    /// What a new picture is taken for.
    private struct Shot: Equatable { let page: String?, at: Date? }

    /// Whether the name is all there is: put down by the user, no room, or a page not loaded since Kelp started.
    private var isName: Bool { pages.isFolded || !hasRoom || entry.id == nil }
    private var isLit: Bool { entry.id.map(AgentPages.of(pages.app).lit.contains) == true }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous), asks = entry.question != nil
        VStack(spacing: 0) {
            if !isName {
                Button {
                    pages.open(entry)
                } label: {
                    page
                }
                .buttonStyle(PointerCardStyle())
                .accessibilityLabel(String(localized: "Show Page"))
                .overlay(alignment: .topTrailing) { if hovering { fold } }
                .task(id: Shot(page: entry.id, at: entry.page?.seen)) { await take() }
            }
            line
        }
        .padding(isName ? 0 : Metrics.hairline)   // the card's edge goes round the picture, not over it
        .frame(width: isName ? nil : Metrics.smallPage.width)
        .frame(maxWidth: Metrics.smallPage.width, alignment: .trailing)
        .fixedSize()
        .clipShape(shape)
        .floatingCard(radius: Metrics.radiusMD)
        .callingEdge(asks, radius: Metrics.radiusMD)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: isName ? String(localized: "Show Picture") : String(localized: "Hide Picture")) {
            pages.isFolded.toggle()
        }
    }

    private var page: some View {
        let shown = pictured == entry.id ? picture : nil
        let size = CGSize(width: Metrics.smallPage.width - 2 * Metrics.hairline, height: Metrics.smallPage.height)
        return Group {
            if let shown {
                Image(nsImage: shown.image).resizable().scaledToFill()
            } else {
                Color(nsColor: .fillRest)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .overlay(alignment: .topLeading) {
            if isLit, let shown, let at = shown.pointer, let color = entry.page?.color {
                let tall = size.width * shown.image.size.height / max(shown.image.size.width, 1)
                AgentPointer(color: color).offset(x: at.x * size.width, y: at.y * tall)
            }
        }
        .clipped()
    }

    private var fold: some View {
        Button {
            pages.isFolded = true
        } label: {
            Image(systemName: "minus").font(.symbol(Metrics.iconSmall)).foregroundStyle(.white)
                .frame(width: Metrics.iconMenu, height: Metrics.iconMenu)
                .background(Color(nsColor: .overPicture), in: RoundedRectangle(cornerRadius: Metrics.radiusXS))
        }
        .buttonStyle(PointerCardStyle())
        .help(String(localized: "Hide Picture")).accessibilityLabel(String(localized: "Hide Picture"))
        .padding(Metrics.gapTight)
    }

    /// The name, and how many more pages there are. A name the user put down brings the picture back; one that asks, or
    /// has no room for a picture, opens the page.
    private var line: some View {
        let asks = entry.question != nil, unfolds = pages.isFolded && hasRoom && entry.id != nil && !asks
        let words = entry.words(pointedAt: hovering)
        return HStack(spacing: Metrics.gap) {
            Button {
                if unfolds { pages.isFolded = false } else { pages.open(entry) }
            } label: {
                HStack(spacing: Metrics.gap) {
                    Image(systemName: "safari").font(.symbol(Metrics.iconSmall))
                    Text(verbatim: words).font(.ui(TextSize.row, weight: asks ? .medium : .regular))
                        .lineLimit(1).truncationMode(.tail)
                    if !isName { Spacer(minLength: 0) }
                }
            }
            .buttonStyle(PointerCardStyle())
            .help(unfolds ? String(localized: "Show Picture") : words)
            if others > 0 {
                MenuButton { menu in
                    for other in pages.entries.dropFirst() { menu.add(other.name) { pages.open(other) } }
                } label: {
                    Text(verbatim: "+\(others)").font(.ui(TextSize.row).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(PointerCardStyle())
                .accessibilityLabel(String(localized: "Other Pages"))
            }
        }
        .foregroundStyle(asks ? Color.textOrange : .primary)
        .padding(.horizontal, Metrics.gapWide)
        .frame(height: Metrics.row)
    }

    private func take() async {
        guard let id = entry.id, let taken = await AgentPages.of(pages.app).handle(id)?.picture(),
            !Task.isCancelled
        else { return }
        (picture, pictured) = (taken, id)
    }
}

/// The agent's pointer over the small picture, where the page's own would be too small to see.
private struct AgentPointer: View {
    let color: NSColor
    private static let size = CGSize(width: 15, height: 17)
    var body: some View {
        let shape = Path { path in
            path.addLines([
                .init(x: 1, y: 1), .init(x: 1, y: 13.5), .init(x: 4.4, y: 10.5), .init(x: 6.6, y: 15.5),
                .init(x: 8.9, y: 14.5), .init(x: 6.7, y: 9.6), .init(x: 11, y: 9.6)
            ])
            path.closeSubpath()
        }
        ZStack {
            shape.fill(Color(nsColor: color))
            shape.stroke(.white, lineWidth: Metrics.hairline)
        }
        .frame(width: Self.size.width, height: Self.size.height).accessibilityHidden(true)
    }
}
