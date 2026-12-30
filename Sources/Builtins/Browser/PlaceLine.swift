// The one line that starts everything, and what it finds under it: on ⌘T's card over the window, and in the page of an
// empty tab.
import AppKit
import DesignKit
import KelpKit
import SwiftUI

extension NSView {
    /// Gives the keys to the line in this view, at once. SwiftUI's own way (`@FocusState`) now and then loses a request
    /// made while the field is still coming into its window.
    func focusLine() {
        layoutSubtreeIfNeeded()   // makes the field
        if let field = Self.field(in: self) { window?.makeFirstResponder(field) }
    }
    private static func field(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(field).first
    }
}

struct PlaceLine<Rest: View>: View {
    let list: AddressSuggestions
    /// What an empty tab's asks for. ⌘T's card says it by what it lists first.
    var asks: String?
    let rows: (_ typed: String, _ suggested: [String], _ site: SiteSearch?) -> [AddressSuggestions.Row]
    let onPick: (AddressSuggestions.Row) -> Void
    /// Closes the card. A line in a page has none: Esc empties it.
    var onClose: (() -> Void)?
    /// What an empty tab has under the line until something is typed in it.
    @ViewBuilder let rest: Rest
    private var history: Bool { list.first == .history }
    @State private var words = ""
    /// The words that the list is for.
    @State private var listed: String?
    /// The site that is searched, and the one Tab would search.
    @State private var site: SiteSearch?
    @State private var offered: SiteSearch?
    private var prompt: String {
        if let site { return String(localized: "Search \(site.name)") }
        return asks
            ?? (history
                ? String(localized: "Search history") : String(localized: "Address, search, or a task for an agent"))
    }

    var body: some View {
        Group { if onClose == nil { inPage } else { onCard } }
            .onExitCommand { onClose.map { $0() } ?? empty() }
            .onAppear { fill() }
            .onChange(of: words) { follow() }
            .onChange(of: list.first) {
                site = nil
                fill()
            }
            .onChange(of: list.suggested) {
                if site == nil { list.fill(rows(typed, list.suggested, nil), again: true) }
            }
    }

    private var onCard: some View {
        VStack(spacing: 0) {
            field.padding([.horizontal, .top], Metrics.pageTop)
                .padding(.bottom, list.rows.isEmpty ? Metrics.pageTop : Metrics.inset)
            found
        }
        .floatingCard(radius: Metrics.radiusXL)
        .padding(Metrics.blockGap)   // its shadow's room; a long list ends inside the window
        .frame(maxHeight: .infinity, alignment: .top)
    }
    private var inPage: some View {
        VStack(spacing: Metrics.gapWide) {
            field.padding(.horizontal, Metrics.pageTop).padding(.vertical, Metrics.inset)
                .background(Color(nsColor: .fillRest), in: .rect(cornerRadius: Metrics.radiusXL, style: .continuous))
            if typed.isEmpty, site == nil {
                rest.padding(.top, Metrics.blockGap + Metrics.gapWide)
            } else if !list.leaves {
                found
            }
        }
    }

    private var field: some View {
        HStack(spacing: Metrics.gapWide) {
            if let site {
                Text(verbatim: site.name).font(.ui(TextSize.heading)).foregroundStyle(.secondary)
                    .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapTight)
                    .background(Color(nsColor: .fillSelected), in: .rect(cornerRadius: Metrics.radiusSM))
            }
            TextField(prompt, text: $words)
                .textFieldStyle(.plain).font(.ui(TextSize.title))
                .onSubmit {
                    follow()
                    list.chosen.map { pick(list.rows[$0]) }
                }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.tab) {
                    follow()
                    return offered.map { search($0) } ?? .ignored
                }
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
    }
    @ViewBuilder private var found: some View {
        if !list.rows.isEmpty {
            SuggestionsView(
                list: list, typed: typed, times: history ? BrowserHistory.times : nil,
                onForget: history ? { forget($0) } : nil, onPick: pick)
        }
    }

    private var typed: String { BrowserHistory.oneLine(words) }
    /// Lists what is found for the words, once: Return can come before SwiftUI says that they changed.
    private func follow() {
        guard listed != words else { return }
        list.leaves = false
        fill()
    }
    private func fill() {
        listed = words
        offered = history || site != nil ? nil : SiteSearch.find(typed, in: BrowserHistory.urls)
        if !history { list.ask(site == nil ? typed : "") }   // what a site is asked isn't for the search engine
        list.fill(rows(typed, list.suggested, site))
    }
    private func pick(_ row: AddressSuggestions.Row) {
        if onClose == nil { if row.isChat { empty() } else { list.leaves = true } }
        onPick(row)
    }
    private func empty() { (words, site) = ("", nil) }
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
