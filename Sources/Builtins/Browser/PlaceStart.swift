// What the browser's empty tab shows: the line for an address, the sites gone to lately, a click away, and at first a
// way to bring what another browser has. Typing turns what is under the line into what ⌘T lists.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

struct PlaceStart: View {
    let place: BrowserPlace, line: AddressSuggestions, isPrivate: Bool
    let onPick: (AddressSuggestions.Row) -> Void

    static func view(_ place: BrowserPlace, _ line: AddressSuggestions, in tab: BrowserTab) -> NSView {
        let host = NSHostingView(
            rootView: PlaceStart(place: place, line: line, isPrivate: tab.isPrivate) { [weak place, weak tab] in
                place?.pick($0, in: tab)
            })
        host.sizingOptions = []
        return host
    }

    /// One address a site: the newest page of it that was at its front, else the site itself.
    nonisolated static func sites(_ visited: [String], most: Int) -> [String] {
        var seen: Set<String> = [], found: [String] = []
        for address in visited where found.count < most {
            guard let site = SiteIcons.site(address), seen.insert(site).inserted, let url = URL(string: address),
                let scheme = url.scheme
            else { continue }
            found.append(scheme + "://" + site + "/")
        }
        return found
    }

    private nonisolated static let parting = HeldRegex(#/\s+[-–—·|•]\s+|:\s+/#)
    /// What a site is called: by itself, in the title of a page of it ("Whale - Wikipedia"), or else by its host.
    nonisolated static func name(_ site: String, titles: [String]) -> String {
        let host = site.lowercased().filter { $0.isLetter || $0.isNumber }
        for title in titles {
            let parts = title.split(separator: parting.regex).map { $0.trimmingCharacters(in: .whitespaces) }
            let own = parts.reversed().first { part in
                let letters = part.lowercased().filter { $0.isLetter || $0.isNumber }
                return letters.count > 2 && host.contains(letters)
            }
            if let own { return own }
        }
        // A server on this Mac is told by what it shows.
        if site.hasPrefix("localhost"), let title = titles.first(where: { !$0.isEmpty }) { return title }
        // "news.example.com" is example.com, and "www.shop.co.uk" is shop.co.uk. A language's site keeps it: "ru.…".
        let labels = site.split(separator: ".")
        var most = labels.dropLast().last.map { $0.count > 3 ? 2 : 3 } ?? 1
        if labels.dropLast(most).last?.count == 2 { most += 1 }
        return Int(labels.last ?? "") == nil ? labels.suffix(most).joined(separator: ".") : site
    }
    /// The other browsers there are to bring things from, asked for while the user is new here.
    @State private var others: [BrowserImport.Source] = []
    private var isNew: Bool { !isPrivate && place.isNewHere }

    private var titles: [String: [String]] {
        let titles = BrowserHistory.titles
        return Dictionary(grouping: BrowserHistory.urls) { SiteIcons.site($0) ?? "" }
            .mapValues { $0.compactMap { titles[$0] } }
    }

    /// How far down its page the line stands, of the page's height.
    private static let down = 0.275

    var body: some View {
        GeometryReader { room in
            let width = max(min(room.size.width - 2 * Metrics.sheetInset, Metrics.quickOpenWidth), 0)
            PlaceLine(
                list: line, asks: isPrivate ? String(localized: "Address or search") : nil,
                rows: { typed, suggested, site in
                    if let site { return place.siteRows(typed, on: site) }
                    // Nothing typed: the sites are under the line.
                    return typed.isEmpty
                        ? [] : place.commandRows(typed, suggested).filter { !isPrivate || !$0.isChat }
                }, onPick: onPick
            ) {
                VStack(spacing: Metrics.blockGap) { rest(width) }
            }
            .frame(width: width)
            .padding(.top, (room.size.height * Self.down).rounded())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task(id: isNew) { if isNew { others = await Task.detached { BrowserImport.sources() }.value } }
        .background(Color(nsColor: .cardGround))
    }

    @ViewBuilder private func rest(_ width: CGFloat) -> some View {
        if isPrivate {
            Label("Kelp keeps no history here. Downloaded files stay.", systemImage: PlaceSpaces.privateIcon)
                .font(.ui(TextSize.body)).foregroundStyle(.secondary)
        } else {
            let sites = Self.sites(BrowserHistory.urls, most: Self.across(width)), titles = titles
            if !sites.isEmpty {
                HStack(spacing: Metrics.gapTight) {
                    ForEach(sites, id: \.self) { address in
                        let site = SiteIcons.site(address) ?? ""
                        SiteTile(address: address, name: Self.name(site, titles: titles[site] ?? []), app: place.app) {
                            onPick(.visited(address, title: ""))
                        }
                    }
                }
            }
            if isNew, !others.isEmpty { bringing }
        }
    }
    /// How many sites stand in a row of this width, seven at most.
    nonisolated static func across(_ width: CGFloat) -> Int {
        min(max(Int((width + Metrics.gapTight) / (Metrics.tileFile + Metrics.gapTight)), 1), 7)
    }

    private var bringing: some View {
        VStack(spacing: Metrics.gapWide) {
            ForEach(others, id: \.self) { other in
                Button("Bring Bookmarks and History from \(other.name)…") {
                    Task { await BrowserImport.bring(other, to: place.app) }
                }
                .buttonStyle(BarButtonStyle())
            }
            Text(
                others.count == 1
                    ? "Nothing changes in \(others[0].name)." : "Nothing changes in the other browser."
            )
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

extension BrowserPlace {
    /// Whether another browser's things are offered: nothing was brought yet, and there are fewer than three tabs.
    var isNewHere: Bool {
        app.uiState[BrowserImport.key] == nil
            && openPages.filter { !$0.address.hasPrefix(PlaceTabs.blank) }.count < 3
    }
}

private struct SiteTile: View {
    let address: String, name: String, app: AppModel, go: () -> Void
    @State private var hovered = false

    var body: some View {
        let host = SiteIcons.site(address) ?? "", size = Metrics.iconHero
        Button(action: go) {
            VStack(spacing: Metrics.gapWide) {
                Image(nsImage: SiteIcons.of(app).icon(address) ?? IconTile.site(host, size: size))
                    .resizable().frame(width: size, height: size)
                Text(verbatim: name).font(.ui(TextSize.row)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, Metrics.inset).padding(.horizontal, Metrics.gap)
            .frame(width: Metrics.tileFile)
            .rowPlate(hovered: hovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(address)
    }
}
