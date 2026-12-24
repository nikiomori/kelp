// What a pinned tab's page shows now (a calendar, a build, an inbox), in a card beside the tab while the pointer rests
// on it. The page stays where it is.
import AppKit
import DesignKit
import KelpKit
import SwiftUI
import WebKit
import os

@MainActor
final class PlaceLookIn {
    private unowned let place: BrowserPlace
    let card = HoverPopover()
    init(_ place: BrowserPlace) { self.place = place }

    /// The page of a tab that stays, while it is loaded and out of sight. One asleep isn't woken for a look.
    func page(_ id: String) -> BrowserTab? {
        guard let page = place.tabs[id], page.stays, let tab = place.live[id], tab.web.url != nil,
            !place.pages.pages.contains(where: { $0 === tab })
        else { return nil }
        return tab
    }

    func point(at id: String, _ hovering: Bool, _ row: NSView) {
        guard hovering, page(id) != nil else { return card.closeSoon() }
        card.open { [weak self, weak row] in
            guard let self, let tab = page(id), let picture = await Self.picture(of: tab),
                !Task.isCancelled, let row, row.window != nil, page(id) === tab, let page = place.tabs[id]
            else { return }
            let view = LookInCard(
                picture: picture, name: page.called, site: SiteIcons.site(tab.uri).map(BrowserHistory.bare) ?? "")
            // Beside the whole side: next to its icon it would cover the other icons.
            var beside = place.side.convert(row.bounds, from: row)
            beside.size.width = place.side.bounds.maxX - beside.minX
            card.show(Popover.host(view), relativeTo: beside, of: place.side, edge: .maxX)
        }
    }

    /// The top of the page, as wide as the card.
    private static func picture(of tab: BrowserTab) async -> NSImage? {
        let web = tab.web, size = web.bounds.size
        guard size.width > 0, size.height > 0 else { return nil }   // it was never on screen
        let shot = WKSnapshotConfiguration()
        shot.rect = NSRect(x: 0, y: 0, width: size.width, height: min(size.height, size.width * 0.75))
        shot.snapshotWidth = NSNumber(value: Double(LookInCard.width))
        do { return try await web.takeSnapshot(configuration: shot) } catch {
            Logger.kelp("browser").info("no picture of a page: \(error.localizedDescription)")   // nor a card
            return nil
        }
    }
}

private struct LookInCard: View {
    let picture: NSImage, name: String, site: String
    static let width = Metrics.cardWidth - 2 * Metrics.gapWide

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Image(nsImage: picture)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.ui(TextSize.body)).lineLimit(1)
                Text(site).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(Metrics.gapWide)
        .frame(width: Metrics.cardWidth)
    }
}
