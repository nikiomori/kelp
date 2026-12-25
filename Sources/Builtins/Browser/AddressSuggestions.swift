// The list under the browser's address field as it is typed in: open tabs, visited pages, and searching for the words.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

@MainActor @Observable
final class AddressSuggestions {
    enum Row: Hashable {
        case tab(PlaceTabs.Page), visited(String, title: String), search(String), suggested(String), ask(String)
        case site(SiteSearch, String)
    }
    private(set) var rows: [Row] = []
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
        return open.map(Row.tab) + pages + search
    }

    /// Before anything is typed: the pages seen last, those still open as their tabs, without the one in front.
    nonisolated static func last(
        _ visited: [String], tabs: [PlaceTabs.Page], titles: [String: String], but front: String?
    ) -> [Row] {
        let open = Dictionary(tabs.map { ($0.address, $0) }) { first, _ in first }
        return BrowserHistory.distinct(visited, titles: titles, but: front).prefix(6)
            .map { address in open[address].map(Row.tab) ?? .visited(address, title: titles[address] ?? "") }
    }

    /// The site's own icon, or nil while none is known.
    func icon(_ address: String) -> NSImage? { place.flatMap { SiteIcons.of($0.app).icon(address) } }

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
    @ObservationIgnored private(set) var asked = ""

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

    func show(_ rows: [Row], under field: NSView, again: Bool = false) {
        take(rows, again: again, first: nil)
        guard card == nil else { return }
        let width = min(max(field.bounds.width, Metrics.popoverWidth), Metrics.quickOpenWidth)
        let card = Popover.make(
            Popover.host(SuggestionsView(list: self) { [weak self] in self?.place?.pick($0) }.frame(width: width)),
            behavior: .semitransient)
        self.card = card
        card.show(relativeTo: .zero, of: field, preferredEdge: field.isFlipped ? .maxY : .minY)
    }

    /// The rows of the command bar, which has no card of its own here: its first row is chosen.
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

struct SuggestionsView: View {
    let list: AddressSuggestions
    /// In the history each page says when it was, and one can go.
    var times: [String: Double] = [:], onForget: ((String) -> Void)?
    let onPick: (AddressSuggestions.Row) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(list.rows.enumerated()), id: \.element) { index, row in
                Button {
                    onPick(row)
                } label: {
                    line(row).padding(.horizontal, Metrics.gapWide)
                        .frame(minHeight: TextSize.of(Metrics.rowSection))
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
        }
        .padding(Metrics.rowPlateInset)
    }

    @ViewBuilder private func site(_ address: String, or symbol: String) -> some View {
        if let icon = list.icon(address) {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: Metrics.appIcon, height: Metrics.appIcon)
                .frame(width: Metrics.iconSlot)
        } else {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: Metrics.iconSlot)
        }
    }

    private func line(_ row: AddressSuggestions.Row) -> some View {
        HStack(spacing: Metrics.gapWide) {
            switch row {
            case .tab(let page):
                site(page.address, or: "square.on.square")
                Text(verbatim: page.name ?? (page.title.isEmpty ? BrowserHistory.bare(page.address) : page.title))
                Spacer(minLength: Metrics.gapWide)
                Text("Go to Tab").foregroundStyle(.secondary)
            case .visited(let address, let title):
                site(address, or: "clock")
                Text(verbatim: title.isEmpty ? BrowserHistory.shown(address) : title).layoutPriority(1)
                if !title.isEmpty {
                    Text(verbatim: BrowserHistory.shown(address)).foregroundStyle(.secondary).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let time = times[address] {
                    Text(verbatim: BrowserHistory.when(time)).foregroundStyle(.secondary).fixedSize()
                }
            case .search(let words):
                let goes = BrowserHistory.isAddress(words)
                site(goes ? BrowserHistory.address(for: words) : "", or: goes ? "globe" : "magnifyingglass")
                Text(goes ? "Go to \(words)" : "Search for “\(words)”")
                Spacer(minLength: 0)
            case .site(let search, let words):
                site(search.address, or: "magnifyingglass")
                Text("Search \(search.name) for “\(words)”")
                Spacer(minLength: 0)
            case .suggested(let words):
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).frame(width: Metrics.iconSlot)
                Text(verbatim: words)
                Spacer(minLength: 0)
            case .ask(let words):
                Image(systemName: "bubble.left").foregroundStyle(.secondary).frame(width: Metrics.iconSlot)
                Text("Ask an agent “\(words)”")
                Spacer(minLength: Metrics.gapWide)
                Text("About This Page").foregroundStyle(.secondary)
            }
        }
        .font(.ui(TextSize.row)).lineLimit(1)
    }
}

extension BrowserPlace {
    func startPage(isPrivate: Bool) -> NSView { PlaceStart.view(self, isPrivate: isPrivate) }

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
        list.show(rows + list.suggested.map(AddressSuggestions.Row.suggested), under: tab.address, again: again)
    }
    func suggestionsTake(_ selector: Selector) -> Bool { suggestions?.take(selector) == true }
    func closeSuggestions() {
        suggestions?.close()
        suggestions = nil
    }
    func pick(_ row: AddressSuggestions.Row) {
        // The page whose address is typed, which can be one over the tab in front, or in a small window.
        let under = suggestions?.under ?? frontPage
        func go(_ address: String) { under.map { self.go(address, in: $0) } }
        switch row {
        case .tab(let page):
            comeForward(from: under)
            closeSuggestions()
            let left = tabs.front
            view.window?.makeFirstResponder(nil)   // the field shows its page's address again
            bring(page.id)
            if let left, tabs[left]?.address == PlaceTabs.blank { tabs.close(left) }   // it was opened to get here
        case .visited(let address, _): go(address)
        case .search(let words): go(BrowserHistory.address(for: words))
        case .suggested(let words): go(BrowserTab.search(words, with: app.settings[SettingKeys.search]))
        case .site(let search, let words): go(BrowserTab.query(words, at: search.address))
        case .ask(let words): ask(words)
        }
    }
}
