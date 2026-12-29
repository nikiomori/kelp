// The list under the browser's address field as it is typed in: open tabs, visited pages, and searching for the words.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

@MainActor @Observable
final class AddressSuggestions {
    enum Row: Hashable {
        case tab(PlaceTabs.Page), visited(String, title: String), search(String), suggested(String)
        case site(SiteSearch, String)
        /// On the one line (`PlaceCommand`): an open chat, the words for the chat in use, and a new chat with them.
        case chat(ListedChat), tell(ListedChat, String), start(repo: String, name: String, String)
        var isTab: Bool { if case .tab = self { true } else { false } }
        var isVisited: Bool { if case .visited = self { true } else { false } }
        /// Whether it leads to a chat, not to a page.
        var isChat: Bool {
            switch self {
            case .chat, .tell, .start: true
            case .tab, .visited, .search, .suggested, .site: false
            }
        }
        /// Something to do with the words typed, not something found by them.
        var isDeed: Bool {
            switch self {
            case .search, .site, .tell, .start: true
            case .tab, .visited, .suggested, .chat: false
            }
        }
    }
    private(set) var rows: [Row] = []
    /// Whether an empty tab goes to what was picked in it: until it's there the words stay, without the list.
    var leaves = false
    /// What the one line lists first.
    var first = PlaceCommand.First.pages
    /// The row the arrows are on. nil: Return takes what is typed.
    var chosen: Int?
    /// What the search engine suggests. Until it answers for the words now, what still fits of its last answer.
    private(set) var suggested: [String] = []
    /// Called when the engine's answer changed the suggestions.
    @ObservationIgnored var onSuggested: () -> Void = {}
    @ObservationIgnored private let pause = Debounce()
    @ObservationIgnored private var card: NSPopover?
    @ObservationIgnored private weak var place: BrowserPlace?
    /// The page whose address is typed: the one in front, or one looked at or in a small window.
    @ObservationIgnored weak var under: BrowserTab?

    init(_ place: BrowserPlace) { self.place = place }
    isolated deinit { card?.close() }

    nonisolated static func rows(
        _ typed: String, tabs: [PlaceTabs.Page], visited: [String], titles: [String: String]
    ) -> [Row] {
        let words = typed.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        let open = tabs.filter { page in
            let text = (BrowserHistory.bare(page.address) + " " + (page.name ?? "") + " " + page.title).lowercased()
            return page.address != PlaceTabs.blank && words.allSatisfy { text.contains($0) }
        }.prefix(3)
        let shown = Set(open.map(\.address))
        let pages = BrowserHistory.matches(typed, in: visited, titles: titles, most: 6)
            .filter { !shown.contains($0) }.map { Row.visited($0, title: titles[$0] ?? "") }
        let search = typed.contains("://") ? [] : [Row.search(typed)]
        return search + open.map(Row.tab) + pages
    }

    /// How many rows are what the words typed can do. They come first and need no heading. An open tab among them is
    /// the one the first letters are of.
    nonisolated static func deeds(_ rows: [Row]) -> Int { rows.lastIndex(where: \.isDeed).map { $0 + 1 } ?? 0 }
    /// The headings over what was found, by the row each stands over. The history has its days (`day`, by address).
    nonisolated static func headings(_ rows: [Row], day: ((String) -> String)? = nil) -> [Int: String] {
        var over: [Int: String] = [:], last: String?
        for index in rows.indices.dropFirst(deeds(rows)) {
            let heading =
                switch rows[index] {
                case .visited(let address, _): day?(address) ?? String(localized: "Visited")
                case .chat: String(localized: "Chats")
                case .suggested: String(localized: "Suggestions")
                default: String(localized: "Open Tabs")
                }
            if heading != last { over[index] = heading }
            last = heading
        }
        return over
    }

    /// Before anything is typed: the pages seen last, those still open as their tabs, without the one in front.
    nonisolated static func last(
        _ visited: [String], tabs: [PlaceTabs.Page], titles: [String: String], but front: String?
    ) -> [Row] {
        let open = Dictionary(tabs.map { ($0.address, $0) }) { first, _ in first }
        return BrowserHistory.distinct(visited, titles: titles, but: front)
            .map { address in open[address].map(Row.tab) ?? .visited(address, title: titles[address] ?? "") }
    }

    /// The site's icon, or its letter while none is known, as in the list of tabs.
    func icon(_ address: String) -> NSImage? { place.map { SiteIcons.of($0.app).shown(address) } }
    /// An agent's logo, that of the one new chats start with if none is named.
    func logo(_ agent: String?) -> NSImage? {
        place.flatMap { $0.app.catalog.icon(agent ?? $0.app.catalog.defaultAgent, size: Metrics.iconMenu) }
    }
    /// The chat of a row, while its state has a mark: as in Quick Open, one with nothing to say has none.
    func marked(_ chat: ListedChat) -> Session? {
        place?.app.session(chat.id).flatMap { $0.cornerStatus != nil || $0.shownStatus == .working ? $0 : nil }
    }

    /// Asks the search engine about the words typed, once the typing pauses for a moment.
    func ask(_ typed: String) {
        pause.cancel()
        asked = typed
        let app = place?.app
        guard let app, app.settings[SettingKeys.suggest], place?.all.isPrivate == false, SearchSuggestions.sends(typed)
        else { return suggested = [] }
        let start = typed.lowercased()
        suggested = suggested.filter { $0.lowercased().hasPrefix(start) && $0.lowercased() != start }
        pause.after(0.15) { [weak self] in
            Task {
                let words = await SearchSuggestions.ask(typed, app.settings[SettingKeys.search])
                guard let self, self.asked == typed, words != self.suggested else { return }
                self.suggested = words
                self.onSuggested()
            }
        }
    }
    /// The words typed. The field may hold more: the rest of an address it completed.
    private(set) var asked = ""

    /// Where the pointer is on screen. A test has its own.
    @ObservationIgnored var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    @ObservationIgnored private var rested = NSPoint.zero
    /// The pointer is over a row, which it chooses once it moves: rows that come under one at rest don't take Return
    /// from the first.
    func point(at index: Int) {
        if pointer() != rested, chosen != index { chosen = index }
    }

    /// Takes the new rows. `again`: the words are the same and more was found, so the chosen row stays chosen.
    private func take(_ rows: [Row], again: Bool, first: Int?) {
        let was = again ? chosen.flatMap { self.rows.indices.contains($0) ? self.rows[$0] : nil } : nil
        (self.rows, chosen, rested) = (rows, was.flatMap(rows.firstIndex(of:)) ?? first, pointer())
    }

    /// Shows the rows on a card under the address's plate, as wide as it.
    func show(_ rows: [Row], under plate: NSView, again: Bool = false) {
        take(rows, again: again, first: nil)
        guard card == nil else { return }
        let width = min(max(plate.bounds.width, Metrics.popoverWidth), Metrics.quickOpenWidth)
        let card = Popover.make(
            Popover.host(TypedSuggestions(list: self) { [weak self] in self?.place?.pick($0) }.frame(width: width)),
            behavior: .semitransient)
        self.card = card
        // A card's text starts where what opened it does; this one's edge stands there.
        card.show(
            relativeTo: plate.bounds.offsetBy(dx: Metrics.popoverInset, dy: 0), of: plate,
            preferredEdge: plate.isFlipped ? .maxY : .minY)
    }

    /// The rows of the one line, which has no card of its own here: its first row is chosen.
    func fill(_ rows: [Row], again: Bool = false) { take(rows, again: again, first: rows.isEmpty ? nil : 0) }
    func move(_ by: Int) {
        rested = pointer()   // the list may scroll under it
        if !rows.isEmpty { chosen = ((chosen ?? (by > 0 ? -1 : 0)) + by + rows.count) % rows.count }
    }

    func close() {
        pause.cancel()
        asked = ""
        card?.close()
        card = nil
    }

    /// Whether the key was the list's: ↑ ↓ choose a row, Return opens it, Esc closes the list.
    func take(_ selector: Selector) -> Bool {
        guard card?.isShown == true else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)):
            guard let chosen else { return false }
            place?.pick(rows[chosen])
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}

/// The list on its card under the address.
private struct TypedSuggestions: View {
    let list: AddressSuggestions, onPick: (AddressSuggestions.Row) -> Void
    var body: some View {
        SuggestionsView(list: list, typed: list.asked, onPick: onPick).padding(.top, Metrics.gapWide)
    }
}

/// The rows of the browser's lists, as Quick Open's: a heading says what those under it are. It is as high as they are,
/// and scrolls where there is less room.
struct SuggestionsView: View {
    let list: AddressSuggestions
    /// The words typed, bold in the names found by them.
    var typed = ""
    /// In the history each page says when it was, under its day, and one can go.
    var times: [String: Double]?, onForget: ((String) -> Void)?
    let onPick: (AddressSuggestions.Row) -> Void
    private var rowHeight: CGFloat { TextSize.of(Metrics.rowMenu) }
    private var headingHeight: CGFloat { TextSize.of(Metrics.rowSection) }

    var body: some View {
        let deeds = AddressSuggestions.deeds(list.rows)
        let headings = AddressSuggestions.headings(
            list.rows, day: times.map { times in { BrowserHistory.day(times[$0]) } })
        // Said, not measured: a long history makes only the rows in sight.
        let height =
            CGFloat(list.rows.count) * rowHeight + CGFloat(headings.count) * headingHeight + Metrics.gapWide
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(list.rows.enumerated()), id: \.element) { index, row in
                        VStack(alignment: .leading, spacing: 0) {   // one with its heading, which scrolls in with it
                            if let heading = headings[index] {
                                Text(verbatim: heading).sectionTitle().padding(.bottom, Metrics.gapTight)
                                    .frame(height: headingHeight, alignment: .bottom)
                                    .padding(.horizontal, Metrics.gapWide).accessibilityAddTraits(.isHeader)
                            }
                            button(row, at: index, isDeed: index < deeds)
                        }
                    }
                }
                .padding([.horizontal, .bottom], Metrics.gapWide)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: list.chosen) { list.chosen.map { scroll.scrollTo(list.rows[$0]) } }
        }
        .frame(idealHeight: height, maxHeight: height)
    }

    private func button(_ row: AddressSuggestions.Row, at index: Int, isDeed: Bool) -> some View {
        Button {
            onPick(row)
        } label: {
            line(row, isDeed: isDeed).padding(.horizontal, Metrics.gapWide).frame(height: rowHeight)
                .rowPlate(hovered: false, selected: index == list.chosen).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { if case .active = $0 { list.point(at: index) } }
        .contextMenu {
            if let onForget, case .visited(let address, _) = row {
                Button("Remove from History") { onForget(address) }
            }
        }
    }

    @ViewBuilder private func icon(_ image: NSImage?, or symbol: String = "magnifyingglass") -> some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(Metrics.lineGap / 2)
            } else {
                Image(systemName: symbol).font(.symbol()).foregroundStyle(.secondary)
            }
        }
        .frame(width: TextSize.of(Metrics.iconMenu), height: TextSize.of(Metrics.iconMenu))
    }
    private func name(_ text: String) -> some View {
        Text(AttributedString(.found(text, by: typed))).layoutPriority(1)
    }
    private func detail(_ text: String) -> some View {
        Text(verbatim: text).font(.ui(TextSize.row)).foregroundStyle(.secondary).truncationMode(.middle)
    }

    private func line(_ row: AddressSuggestions.Row, isDeed: Bool) -> some View {
        HStack(spacing: Metrics.gapWide) {
            switch row {
            case .tab(let page) where isDeed:
                icon(list.icon(page.address))
                Text("Go to \(BrowserHistory.shown(page.address))")
            case .tab(let page):
                icon(list.icon(page.address))
                name(page.name ?? (page.title.isEmpty ? BrowserHistory.bare(page.address) : page.title))
            case .visited(let address, let title):
                icon(list.icon(address))
                name(title.isEmpty ? BrowserHistory.shown(address) : title)
                if !title.isEmpty { detail(BrowserHistory.shown(address)) }
            case .search(let words) where BrowserHistory.isAddress(words):
                icon(list.icon(BrowserWords.address(BrowserHistory.address(for: words))))
                Text("Go to \(words)")
            case .search(let words):
                icon(nil)
                Text("Search for “\(words)”")
            case .site(let search, let words):
                icon(list.icon(search.address))
                Text("Search \(search.name) for “\(words)”")
            case .suggested(let words):
                icon(nil)
                name(words)
            case .chat(let chat):
                icon(list.logo(chat.agent))
                name(chat.title)
                detail(chat.project)
            case .tell(let chat, _):
                icon(list.logo(chat.agent))
                Text("Ask in “\(chat.title)”")
            case .start(_, let project, _):
                icon(list.logo(nil))
                Text("Start a chat in \(project)")
            }
            Spacer(minLength: Metrics.gapWide)
            end(row)
        }
        .font(.ui(TextSize.body)).lineLimit(1)
    }
    /// What stands at the row's end: when a page was seen, or that a chat is at work.
    @ViewBuilder private func end(_ row: AddressSuggestions.Row) -> some View {
        if case .chat(let chat) = row, let session = list.marked(chat) {
            StatusIcon(status: session.shownStatus, of: session).fixedSize()
        }
        if case .visited(let address, _) = row, let time = times?[address] {
            Text(Date(timeIntervalSinceReferenceDate: time), style: .time)
                .font(.ui(TextSize.caption)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
    }
}

extension BrowserPlace {
    /// Goes to an address from the user's tab in front, which comes in sight: out of sight it may have no page to go
    /// from.
    func go(_ address: String) {
        app.workbench.showWeb()
        app.workbench.choseOwnTab()
        guard let tab = frontPage else { return closeSuggestions() }
        go(address, in: tab)
    }

    /// `again`: the words are the same, and the search engine answered.
    func suggest(under tab: BrowserTab, again: Bool = false) {
        let list = suggestions ?? AddressSuggestions(self)
        if !again { list.ask(tab.address.stringValue.trimmingCharacters(in: .whitespaces)) }
        let typed = list.asked
        let rows = AddressSuggestions.rows(
            typed, tabs: tabs.pages.filter { $0.id != shownTab }, visited: BrowserHistory.urls,
            titles: BrowserHistory.titles)
        guard !rows.isEmpty, tab.view.window != nil else { return closeSuggestions() }
        (suggestions, list.under) = (list, tab)
        list.onSuggested = { [weak self, weak tab] in
            if let tab { self?.suggest(under: tab, again: true) }
        }
        list.show(
            rows + list.suggested.map(AddressSuggestions.Row.suggested), under: tab.plate ?? tab.address, again: again)
    }
    func closeSuggestions() {
        suggestions?.close()
        suggestions = nil
    }
    /// From the page whose address is typed, which can be one over the tab in front, or in a small window.
    func pick(_ row: AddressSuggestions.Row) { pick(row, in: suggestions?.under ?? frontPage) }
    func pick(_ row: AddressSuggestions.Row, in under: BrowserTab?) {
        func go(_ address: String) { under.map { self.go(address, in: $0) } }
        switch row {
        case .tab(let page):
            comeForward(from: under)
            closeSuggestions()
            let left = tabs.front
            view.window?.makeFirstResponder(nil)   // the field shows its page's address again
            bring(page.id)
            // It was opened to get here, maybe to a tab of another space.
            guard let left, let space = all.space(of: left) else { return }
            if all.spaces[space].tabs[left]?.address == PlaceTabs.blank { all.spaces[space].tabs.close(left) }
        case .visited(let address, _): go(address)
        case .search(let words): go(BrowserHistory.address(for: words))
        case .suggested(let words): go(BrowserTab.search(words, with: app.settings[SettingKeys.search]))
        case .site(let search, let words): go(BrowserTab.query(words, at: search.address))
        case .chat, .tell, .start: openNew(row)   // only the one line has them
        }
    }
}
