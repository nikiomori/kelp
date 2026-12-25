// The browser's command bar (⌘T): one field over the page for an address, a search, a tab in any space, or a question
// to an agent.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

@MainActor
final class PlaceCommand: NSView {
    let list: AddressSuggestions
    private let host: NSHostingView<CommandView>
    private let onClose: () -> Void

    init(_ place: BrowserPlace, history: Bool = false, onClose: @escaping () -> Void) {
        let list = AddressSuggestions(place)
        (self.list, self.onClose) = (list, onClose)
        host = NSHostingView(
            rootView: CommandView(
                list: list, history: history,
                rows: { [weak place] typed, suggested, site in
                    if let site { return place?.siteRows(typed, on: site) ?? [] }
                    return (history ? place?.historyRows(typed) : place?.commandRows(typed, suggested)) ?? []
                },
                onPick: { [weak place] row in
                    onClose()
                    place?.openNew(row)
                }, onClose: onClose))
        super.init(frame: .zero)
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let width = min(Metrics.quickOpenWidth, bounds.width - 2 * Metrics.sheetInset)
        host.frame = NSRect(
            x: ((bounds.width - width) / 2).rounded(), y: (bounds.height / 5).rounded(), width: width,
            height: bounds.height * 4 / 5)
    }
    /// Gives the keys to its field again, once they were elsewhere (in a chat, to copy from).
    func focus() { window?.makeFirstResponder(Self.field(in: host)) }
    private static func field(in view: NSView) -> NSView? {
        view is NSTextField ? view : view.subviews.lazy.compactMap(field).first
    }

    /// A click beside the bar closes it.
    override func mouseDown(with event: NSEvent) { onClose() }
}

private struct CommandView: View {
    let list: AddressSuggestions, history: Bool
    let rows: (_ typed: String, _ suggested: [String], _ site: SiteSearch?) -> [AddressSuggestions.Row]
    let onPick: (AddressSuggestions.Row) -> Void, onClose: () -> Void
    @State private var words = ""
    /// The site that is searched, and the one Tab would search.
    @State private var site: SiteSearch?
    private var offered: SiteSearch? {
        history || site != nil ? nil : SiteSearch.find(typed, in: BrowserHistory.urls)
    }
    private var asks: String {
        if let site { return String(localized: "Search \(site.name)") }
        return history
            ? String(localized: "Search history") : String(localized: "Search, enter an address, or find a tab")
    }
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Metrics.gapWide) {
                if let site {
                    Text(verbatim: site.name).font(.ui(TextSize.heading)).foregroundStyle(.secondary)
                        .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapTight)
                        .background(Color(nsColor: .fillSelected), in: .rect(cornerRadius: Metrics.radiusSM))
                }
                TextField(asks, text: $words)
                    .textFieldStyle(.plain).font(.ui(TextSize.title)).focused($typing)
                    .onSubmit { list.chosen.map { onPick(list.rows[$0]) } }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.tab) { offered.map { search($0) } ?? .ignored }
                    .onKeyPress(keys: [.delete, "\u{7F}"]) { _ in   // the second is what the key itself sends
                        site != nil && words.isEmpty ? search(nil) : .ignored
                    }
                if let offered {
                    Button {
                        _ = search(offered)
                    } label: {
                        Text("Tab to search \(offered.name)").font(.ui(TextSize.row)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).fixedSize()
                }
            }
            .padding(Metrics.pageTop)
            if !list.rows.isEmpty {
                Divider()
                if history {
                    ScrollViewReader { scroll in
                        ScrollView {
                            SuggestionsView(list: list, times: BrowserHistory.times, onForget: forget, onPick: onPick)
                        }
                        .onChange(of: list.chosen) { list.chosen.map { scroll.scrollTo(list.rows[$0]) } }
                    }
                } else {
                    SuggestionsView(list: list, onPick: onPick)
                }
            }
        }
        .floatingCard(radius: Metrics.radiusXL)
        .padding(.bottom, Metrics.blockGap)   // its shadow's room; a long history ends inside the window
        .frame(maxHeight: .infinity, alignment: .top)
        .onExitCommand(perform: onClose)
        .onAppear {
            fill()
            typing = true
        }
        .onChange(of: words) { fill() }
        .onChange(of: list.suggested) { if site == nil { list.fill(rows(typed, list.suggested, nil), again: true) } }
    }

    private var typed: String { words.trimmingCharacters(in: .whitespaces) }
    private func fill() {
        if !history { list.ask(site == nil ? typed : "") }   // what a site is asked isn't for the search engine
        list.fill(rows(typed, list.suggested, site))
    }
    /// Searches a site, or with none everything again.
    private func search(_ other: SiteSearch?) -> KeyPress.Result {
        (site, words) = (other, "")
        fill()
        return .handled
    }
    private func forget(_ address: String) {
        BrowserHistory.forget(address)
        list.fill(rows(typed, [], nil), again: true)
    }
    private func move(_ by: Int) -> KeyPress.Result {
        list.move(by)
        return .handled
    }
}

extension BrowserPlace {
    /// ⌘T: the command bar over the page. The tab opens once it's said what goes in it.
    func newTab() { showCommand() }
    /// Shows the command bar, or closes the one in sight.
    func showCommand(history: Bool = false) {
        let closes = command != nil && app.workbench.inPlace
        app.workbench.showWeb()
        if command != nil { closeCommand() }
        if closes { return }
        closeSuggestions()
        let bar = PlaceCommand(self, history: history) { [weak self] in self?.closeCommand() }
        command = bar
        half.cover(with: bar)
    }
    func closeCommand() {
        command?.removeFromSuperview()
        command = nil
        focus()
    }
    /// Does what was chosen in the command bar: a page or a search opens in a tab of its own.
    func openNew(_ row: AddressSuggestions.Row) {
        switch row {
        case .tab(let page): bring(page.id)
        case .visited(let address, _): opens(address)
        case .search(let words): opens(BrowserHistory.address(for: words))
        case .suggested(let words): opens(BrowserTab.search(words, with: app.settings[SettingKeys.search]))
        case .site(let search, let words): opens(BrowserTab.query(words, at: search.address))
        case .ask(let words): ask(words)
        }
    }

    func commandRows(_ typed: String, _ suggested: [String] = []) -> [AddressSuggestions.Row] {
        // After what was visited here, the tabs of the user's other Macs.
        let there = typed.isEmpty || all.isPrivate ? [] : OtherMacs.of(app).pages
        let visited = BrowserHistory.urls + there.map(\.address)
        let titles = BrowserHistory.titles.merging(there.map { ($0.address, $0.title) }) { here, _ in here }
        let open = (openPages + (all.isPrivate ? tabs.pages : [])).filter { $0.id != shownTab }
        guard !typed.isEmpty else {
            return AddressSuggestions.last(visited, tabs: open, titles: titles, but: tabs[shownTab ?? ""]?.address)
        }
        let found = AddressSuggestions.rows(typed, tabs: open, visited: visited, titles: titles)
        let asks: [AddressSuggestions.Row] = guest != nil || frontPage?.page.url == nil ? [] : [.ask(typed)]
        let first = Self.top(typed, tabs: open, visited: visited)
        let all = first.map { [$0, .search(typed)] } ?? [.search(typed)]
        return all + found.filter { !all.contains($0) } + suggested.map { .suggested($0) } + asks
    }
    /// The site the first letters are of, as other browsers go there: its tab if it's open, else its address.
    nonisolated static func top(
        _ typed: String, tabs: [PlaceTabs.Page], visited: [String]
    ) -> AddressSuggestions.Row? {
        guard let rest = BrowserHistory.completion(typed, in: visited) else { return nil }
        let site = typed.lowercased() + rest
        let open = tabs.first { [site, site + "/"].contains(BrowserHistory.bare($0.address).lowercased()) }
        return open.map { .tab($0) } ?? .search(site)
    }
    /// The pages visited, newest first, or those with every word typed.
    func historyRows(_ typed: String) -> [AddressSuggestions.Row] {
        let visited = BrowserHistory.urls, titles = BrowserHistory.titles
        let found =
            typed.isEmpty
            ? Array(BrowserHistory.distinct(visited, titles: titles).prefix(200))
            : BrowserHistory.matches(typed, in: visited, titles: titles, most: 200)
        return found.map { .visited($0, title: titles[$0] ?? "") }
    }
}
