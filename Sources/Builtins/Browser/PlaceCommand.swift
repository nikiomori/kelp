// The browser's command bar (⌘T): one field over the page for an address, a search, a tab in any space, or a question
// to an agent.
import AppKit
import DesignKit
import KelpKit
import SwiftUI

@MainActor
final class PlaceCommand: NSView {
    private let list: AddressSuggestions
    private let host: NSHostingView<CommandView>
    private let onClose: () -> Void

    init(_ place: BrowserPlace, history: Bool = false, onClose: @escaping () -> Void) {
        let list = AddressSuggestions(place)
        (self.list, self.onClose) = (list, onClose)
        host = NSHostingView(
            rootView: CommandView(
                list: list, history: history,
                rows: { [weak place] typed, suggested in
                    (history ? place?.historyRows(typed) : place?.commandRows(typed, suggested)) ?? []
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
    /// A click beside the bar closes it.
    override func mouseDown(with event: NSEvent) { onClose() }
}

private struct CommandView: View {
    let list: AddressSuggestions, history: Bool
    let rows: (_ typed: String, _ suggested: [String]) -> [AddressSuggestions.Row]
    let onPick: (AddressSuggestions.Row) -> Void, onClose: () -> Void
    @State private var words = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField(
                history
                    ? String(localized: "Search history")
                    : String(localized: "Search, enter an address, or find a tab"), text: $words
            )
            .textFieldStyle(.plain).font(.ui(TextSize.title)).focused($typing)
            .padding(Metrics.pageTop)
            .onSubmit { list.chosen.map { onPick(list.rows[$0]) } }
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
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
        .onChange(of: list.suggested) { list.fill(rows(typed, list.suggested), again: true) }
    }

    private var typed: String { words.trimmingCharacters(in: .whitespaces) }
    private func fill() {
        if !history { list.ask(typed) }
        list.fill(rows(typed, list.suggested))
    }
    private func forget(_ address: String) {
        BrowserHistory.forget(address)
        list.fill(rows(typed, []), again: true)
    }
    private func move(_ by: Int) -> KeyPress.Result {
        list.move(by)
        return .handled
    }
}

extension BrowserPlace {
    func commandRows(_ typed: String, _ suggested: [String] = []) -> [AddressSuggestions.Row] {
        let visited = BrowserHistory.urls, titles = BrowserHistory.titles
        let open = (all.isPrivate ? all : all.kept).pages.filter { $0.id != tabs.front }
        guard !typed.isEmpty else {
            return AddressSuggestions.last(visited, tabs: open, titles: titles, but: tabs[tabs.front ?? ""]?.address)
        }
        let found = AddressSuggestions.rows(typed, tabs: open, visited: visited, titles: titles)
        let asks: [AddressSuggestions.Row] = frontPage?.page.url == nil ? [] : [.ask(typed)]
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
