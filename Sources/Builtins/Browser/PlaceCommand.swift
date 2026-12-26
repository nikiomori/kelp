// The one line that starts everything (⌘T, ⌘N): an address, a search, an open tab or chat, or a task for an agent.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// It is a window of its own over the main one, as Quick Open is: whatever opens below meanwhile, the keys stay in it.
@MainActor
final class PlaceCommand: NSPanel {
    /// What it lists first. The history is a list of its own.
    enum First { case pages, chats, history }
    let list: AddressSuggestions
    private let onClose: () -> Void, onEscape: () -> Void

    init(_ place: BrowserPlace, _ first: First, onClose: @escaping () -> Void, onEscape: @escaping () -> Void) {
        let list = AddressSuggestions(place)
        (self.list, self.onClose, self.onEscape) = (list, onClose, onEscape)
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        list.first = first
        title = String(localized: "Address, search, or a task for an agent")   // VoiceOver reads it
        isReleasedWhenClosed = false
        hidesOnDeactivate = false   // a panel would, and a click back in the window would lose what is typed
        (isOpaque, backgroundColor, hasShadow) = (false, .clear, false)   // the card in it casts its own
        animationBehavior = .none
        contentView = NSHostingView(
            rootView: CommandView(
                list: list,
                rows: { [weak place, unowned list] typed, suggested, site in
                    guard let place else { return [] }
                    if let site { return place.siteRows(typed, on: site) }
                    if list.first == .history { return place.historyRows(typed) }
                    return place.commandRows(typed, suggested, chats: list.first == .chats)
                },
                onPick: { [weak place] row in
                    onClose()
                    place?.openNew(row)
                }, onClose: onEscape))
        NotificationCenter.default.addObserver(
            self, selector: #selector(keysMoved), name: NSWindow.didBecomeKeyNotification, object: nil)
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }

    /// It goes once another window of Kelp's has the keys. While another app does it stays, for an address to be copied
    /// there.
    @objc private func keysMoved(_ note: Notification) {
        if !isLeaving, note.object as? NSWindow !== self { onClose() }
    }
    private var isLeaving = false

    func show(over window: NSWindow) {
        let room = window.frame, margin = Metrics.blockGap   // round the card, for its shadow
        let width = min(Metrics.quickOpenWidth, room.width - 2 * Metrics.sheetInset) + 2 * margin
        let top = room.maxY - (room.height / 5).rounded() + margin
        let frame = NSRect(x: (room.midX - width / 2).rounded(), y: room.minY, width: width, height: top - room.minY)
        setFrame(frame, display: false)
        floatIn()
        window.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
    }
    /// The keys go back to what had them, unless another window took them.
    func goAway() {
        isLeaving = true
        if isKeyWindow { parent?.makeKey() }
        floatAway()
    }
}

private struct CommandView: View {
    let list: AddressSuggestions
    let rows: (_ typed: String, _ suggested: [String], _ site: SiteSearch?) -> [AddressSuggestions.Row]
    let onPick: (AddressSuggestions.Row) -> Void, onClose: () -> Void
    private var history: Bool { list.first == .history }
    @State private var words = ""
    /// The site that is searched, and the one Tab would search.
    @State private var site: SiteSearch?
    private var offered: SiteSearch? {
        history || site != nil ? nil : SiteSearch.find(typed, in: BrowserHistory.urls)
    }
    private var asks: String {
        if let site { return String(localized: "Search \(site.name)") }
        return history
            ? String(localized: "Search history") : String(localized: "Address, search, or a task for an agent")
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
        .padding(Metrics.blockGap)   // its shadow's room; a long history ends inside the window
        .frame(maxHeight: .infinity, alignment: .top)
        .onExitCommand(perform: onClose)
        .onAppear {
            fill()
            typing = true
        }
        .onChange(of: words) { fill() }
        .onChange(of: list.first) {
            site = nil
            fill()
        }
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
    /// ⌘T: the line over the window. The tab opens once it's said what goes in it.
    func newTab() { showCommand() }
    /// ⌘N beside a page: the same line, with a new chat first.
    func newChat() {
        if smallWithKeys != nil { comeForward() }
        showCommand(.chats)
    }
    /// Shows the line, or closes it with the key that opened it. The other key only changes what comes first.
    func showCommand(_ first: PlaceCommand.First = .pages) {
        if let command {
            if command.list.first == first { closeCommand() } else { command.list.first = first }
            return
        }
        let was = app.workbench.sight
        if first != .chats { app.workbench.showWeb() }
        guard let window = view.window else { return }
        closeSuggestions()
        let line = PlaceCommand(self, first) { [weak self] in
            self?.closeCommand()
        } onEscape: { [weak self] in   // nothing was chosen: back to what was in sight
            self?.closeCommand()
            self?.app.workbench.see(was)
        }
        command = line
        line.show(over: window)
    }
    func closeCommand() {
        let line = command
        command = nil
        line?.goAway()
    }
    /// Does what was chosen on the line: a page or a search opens in a tab of its own.
    func openNew(_ row: AddressSuggestions.Row) {
        switch row {
        case .tab(let page): bring(page.id)
        case .visited(let address, _): opens(address)
        case .search(let words): opens(BrowserHistory.address(for: words))
        case .suggested(let words): opens(BrowserTab.search(words, with: app.settings[SettingKeys.search]))
        case .site(let search, let words): opens(BrowserTab.query(words, at: search.address))
        case .ask(let words): ask(words)
        case .chat(let chat): app.workbench.focus(session: chat.id)
        case .tell(let chat, let words): tell(chat, words)
        case .start(let repo, _, let words): app.workbench.newChat(repo: repo, prompt: words.isEmpty ? nil : words)
        }
    }

    /// What the line finds for the words typed, as much as is read at a glance. Its key says what comes first, pages or
    /// `chats`.
    func commandRows(_ typed: String, _ suggested: [String] = [], chats: Bool = false) -> [AddressSuggestions.Row] {
        // After what was visited here, the tabs of the user's other Macs.
        let there = typed.isEmpty || all.isPrivate ? [] : OtherMacs.of(app).pages
        let visited = BrowserHistory.urls + there.map(\.address)
        let titles = BrowserHistory.titles.merging(there.map { ($0.address, $0.title) }) { here, _ in here }
        let open = (openPages + (all.isPrivate ? tabs.pages : [])).filter { $0.id != shownTab }
        let tasks = tasks(typed), talks = openChats
        guard !typed.isEmpty else {
            let pages = AddressSuggestions.last(visited, tabs: open, titles: titles, but: tabs[shownTab ?? ""]?.address)
            let others = talks.filter { $0.id != chat }.map(AddressSuggestions.Row.chat)
            return chats ? tasks + others.prefix(4) + pages.prefix(3) : pages + others.prefix(2)
        }
        let found = AddressSuggestions.rows(typed, tabs: open, visited: visited, titles: titles)
        let goes = [Self.top(typed, tabs: open, visited: visited), .search(typed)].compactMap { $0 }
        let first = chats ? tasks.reversed() + goes : goes + tasks
        let others = found.filter { !goes.contains($0) }, pages = others.filter(\.isTab)
        let named = ListedChat.matching(typed, talks).map(AddressSuggestions.Row.chat)
        let known = first + (chats ? named + pages : pages + named).prefix(4)
        let asks: [AddressSuggestions.Row] = guest != nil || frontPage?.page.url == nil ? [] : [.ask(typed)]
        let more = others.filter { !$0.isTab }.prefix(4) + suggested.map { .suggested($0) }
        return known + more.prefix(Self.mostRows - known.count - asks.count) + asks
    }
    private static let mostRows = 12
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
