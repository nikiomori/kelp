// The page an agent works in, as a small live picture over its chat. It stands for the page until the user opens it, on
// a card over the chats or beside them.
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

    /// Opens the page: in the place of the one that stands beside the chat, or else on a card over the chats, where
    /// nothing moves for it.
    func open(_ entry: Entry) {
        guard let workspace = app.session(session)?.worktreeId else { return }
        let bench = app.workbench, tab = bench.smallPages(of: session).first { $0.id == entry.tab }
        if !bench.hasPageBeside(workspace), let tab, let page = bench.content(tab, in: workspace) as? BrowserTab {
            let card = PlaceGlance(page, overChats: true) { [weak page] way in
                if let page { bench.endLook(at: page) }
                if way == .split { bench.showSmallPage(entry.tab, workspace: workspace) }
            }
            bench.look(at: page, of: session, on: card)
        } else {
            bench.showSmallPage(entry.tab, workspace: workspace)
        }
        entry.id.flatMap(AgentPages.of(app).handle)?.bringForward()
    }

    /// The page the picture is of: the first one, from when there is something to see of it. Until then the one before
    /// stays, or nothing does. One that asks, is only a name, or is `late` to draw doesn't wait for its picture.
    func shown(hasRoom: Bool, late: String?) -> Entry? {
        let all = entries, pictures = AgentPages.of(app).pictures
        guard let first = all.first, let id = first.id, hasRoom, !isFolded, first.question == nil, late != id,
            pictures[id] == nil
        else { return all.first }
        return all.first { $0.id.map { pictures[$0] != nil } == true }
    }

    /// The picture for the chat's corner; nil without a page to show.
    static func corner(_ session: String, _ room: CGSize, _ app: AppModel) -> AnyView? {
        let pages = SmallPages(app: app, session: session)
        guard let first = pages.entries.first else { return nil }
        return AnyView(SmallPageView(pages: pages, first: first, hasRoom: fits(room)))
    }
}

/// Brings the small page over its chat once there is something to see of it, and takes its picture after each thing the
/// agent does there, only while the chat is on screen.
struct SmallPageView: View {
    let pages: SmallPages, first: SmallPages.Entry, hasRoom: Bool
    /// The page whose picture took too long: its name shows till it's there.
    @State private var late: String?
    @State private var wait = Debounce()
    /// How long nothing shows of a page that hasn't drawn.
    private static let patience = 2.0

    /// What a new picture is taken for.
    private struct Shot: Equatable { let page: String?, at: Date?, isName: Bool }
    private var isName: Bool { pages.isFolded || !hasRoom || first.id == nil }

    var body: some View {
        ZStack {
            if let entry = pages.shown(hasRoom: hasRoom, late: late) {
                SmallPageCard(pages: pages, entry: entry, hasRoom: hasRoom)
                    .transition(.offset(y: Metrics.gapWide).combined(with: .opacity))
            }
        }
        .task(id: Shot(page: first.id, at: first.page?.seen, isName: isName)) { await take() }
        .onChange(of: first.id, initial: true) { _, id in
            wait.after(Self.patience) { Self.moving { late = id } }
        }
    }

    private func take() async {
        if !isName, let id = first.id { await Self.take(id, AgentPages.of(pages.app)) }
    }
    /// On its card, or beside the chat, the page is another size than in its picture.
    static func take(_ id: String, _ all: AgentPages) async {
        guard let page = all.handle(id), page.view.window == nil, let taken = await page.picture(), !Task.isCancelled
        else { return }
        if all.pictures[id] == nil { moving { all.pictures[id] = taken } } else { all.pictures[id] = taken }
    }
    private static func moving(_ change: () -> Void) {
        withAnimation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), change)
    }
}

/// The page a chat used last, as wide as its place (`ShellContributions.chatPicture`). Nothing until it has drawn.
struct PageFace: View {
    let id: String, all: AgentPages

    static func of(_ session: String, _ app: AppModel) -> AnyView? {
        let all = AgentPages.of(app)
        return last(session, all).map { AnyView(PageFace(id: $0, all: all)) }
    }
    /// The page the chat was last seen to use.
    static func last(_ session: String, _ all: AgentPages) -> String? {
        all.pages.filter { $0.value.session == session && !$0.value.coming }
            .max {
                ($0.value.steps.last?.at ?? .distantPast, $0.key) < ($1.value.steps.last?.at ?? .distantPast, $1.key)
            }?
            .key
    }

    var body: some View {
        ZStack {
            if let picture = all.pictures[id] {
                let high = Metrics.chatPictureRow
                Image(nsImage: picture.image).resizable().scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: high, maxHeight: high, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
        .task(id: all.pages[id]?.seen) { await SmallPageView.take(id, all) }
    }
}

/// The picture, and under it the page's name, or the agent's question; under the pointer, its last step.
private struct SmallPageCard: View {
    let pages: SmallPages, entry: SmallPages.Entry, hasRoom: Bool
    @State private var hovering = false

    private var picture: BrowserTab.Picture? { entry.id.flatMap { AgentPages.of(pages.app).pictures[$0] } }
    /// Whether the name is all there is: put down by the user, no room, or a page not loaded since Kelp started.
    private var isName: Bool { pages.isFolded || !hasRoom || entry.id == nil }
    private var isLit: Bool { entry.id.map(AgentPages.of(pages.app).lit.contains) == true }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous), asks = entry.question != nil
        VStack(spacing: 0) {
            if !isName, let picture {
                Button {
                    pages.open(entry)
                } label: {
                    page(picture)
                }
                .buttonStyle(PointerCardStyle())
                .accessibilityLabel(String(localized: "Show Page"))
                .overlay(alignment: .topTrailing) { if hovering { fold } }
                .transition(.offset(y: -Metrics.smallPage.height))   // it opens above the name of a page that was late
            }
            line
        }
        .geometryGroup()   // a picture that comes moves with the card, which may grow upwards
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

    private func page(_ shown: BrowserTab.Picture) -> some View {
        let size = CGSize(width: Metrics.smallPage.width - 2 * Metrics.hairline, height: Metrics.smallPage.height)
        return Image(nsImage: shown.image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height, alignment: .top)
            .overlay(alignment: .topLeading) {
                if isLit, let at = shown.pointer, let color = entry.page?.color {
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
        let words = entry.words(pointedAt: hovering), others = pages.entries.filter { $0.tab != entry.tab }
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
            if !others.isEmpty {
                MenuButton { menu in
                    for other in others { menu.add(other.name) { pages.open(other) } }
                } label: {
                    Text(verbatim: "+\(others.count)").font(.ui(TextSize.row).monospacedDigit())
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
