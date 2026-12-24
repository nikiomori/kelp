// What the browser's new tab shows: the sites gone to lately, a click away.
import AppKit
import DesignKit
import KelpKit
import SwiftUI

struct PlaceStart: View {
    let place: BrowserPlace, isPrivate: Bool

    static func view(_ place: BrowserPlace, isPrivate: Bool) -> NSView {
        let host = NSHostingView(rootView: PlaceStart(place: place, isPrivate: isPrivate))
        host.sizingOptions = []
        return host
    }

    /// One address a site: the newest page of it that was at its front, else the site itself.
    nonisolated static func sites(_ visited: [String], most: Int = 10) -> [String] {
        var seen: Set<String> = [], found: [String] = []
        for address in visited where found.count < most {
            guard let site = SiteIcons.site(address), seen.insert(site).inserted, let url = URL(string: address),
                let scheme = url.scheme
            else { continue }
            found.append(scheme + "://" + site + "/")
        }
        return found
    }

    /// What a site is called: by itself, in the title of a page of it ("Whale - Wikipedia"), or else by its host.
    nonisolated static func name(_ site: String, titles: [String]) -> String {
        let host = site.lowercased().filter { $0.isLetter || $0.isNumber }
        for title in titles {
            let parts = title.split(separator: #/\s+[-–—·|•]\s+|:\s+/#).map { $0.trimmingCharacters(in: .whitespaces) }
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
    private var titles: [String: [String]] {
        let titles = BrowserHistory.titles
        return Dictionary(grouping: BrowserHistory.urls) { SiteIcons.site($0) ?? "" }
            .mapValues { $0.compactMap { titles[$0] } }
    }

    var body: some View {
        let sites = isPrivate ? [] : Self.sites(BrowserHistory.urls)
        VStack {
            if isPrivate {
                EmptyState(String(localized: "Private Tabs"), symbol: PlaceSpaces.privateIcon) {
                    Text(
                        "Kelp keeps no history here. Close the space and its logins are gone. Downloaded files stay."
                    )
                }
            } else if sites.isEmpty {
                Text("Type an address or what to search for").font(.ui(TextSize.body)).foregroundStyle(.secondary)
            } else {
                let titles = titles
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(Metrics.legendTile), spacing: Metrics.inset), count: 5),
                    spacing: Metrics.blockGap
                ) {
                    ForEach(sites, id: \.self) { address in
                        let site = SiteIcons.site(address) ?? ""
                        SiteTile(address: address, name: Self.name(site, titles: titles[site] ?? []), place: place)
                    }
                }
            }
        }
        .padding(.top, Metrics.tileFile)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .cardGround))
    }
}

extension Metrics {
    fileprivate static let legendTile: CGFloat = tileFile + 2 * inset
}

private struct SiteTile: View {
    let address: String, name: String, place: BrowserPlace
    @State private var hovered = false

    var body: some View {
        let host = SiteIcons.site(address) ?? ""
        Button {
            place.go(address)
        } label: {
            VStack(spacing: Metrics.gapWide) {
                Image(nsImage: SiteIcons.of(place.app).icon(address) ?? IconTile.site(host, size: Metrics.iconEmpty))
                    .resizable().frame(width: Metrics.iconEmpty, height: Metrics.iconEmpty)
                Text(verbatim: name).font(.ui(TextSize.row)).lineLimit(1)
            }
            .padding(.vertical, Metrics.inset).padding(.horizontal, Metrics.gap)
            .frame(maxWidth: .infinity)
            .rowPlate(hovered: hovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(address)
    }
}
