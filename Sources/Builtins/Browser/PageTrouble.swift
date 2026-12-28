// What stands in place of a page that doesn't open: what happened, what comes next, and a button for it. It is Kelp's
// own view over the web one, so no site can press its buttons.
import AppKit
import DesignKit
import KelpKit
import SwiftUI

struct PageTrouble: Equatable {
    let symbol: String, title: String, text: String
    var kind = Kind.site
    enum Kind {
        case site
        /// A server on this Mac, which the page waits for.
        case server
        /// A certificate that can't be checked, which the user can pass over.
        case certificate
    }

    /// Why the page at `url` didn't open. `isCut`: the tab itself is set to Offline.
    static func of(_ error: NSError, at url: URL?, isCut: Bool = false) -> Self {
        let site = url.flatMap { SiteIcons.site($0.absoluteString) } ?? url?.host ?? ""
        if isCut {
            return .init(
                symbol: "wifi.slash", title: String(localized: "This tab is set to Offline"),
                text: String(localized: "Set its network to Full Speed to open \(site)."))
        }
        let isServer = url.map { BrowserTab.isLocal($0) && $0.port != nil } == true   // it is known by its port
        switch error.domain == NSURLErrorDomain && !site.isEmpty ? error.code : 0 {
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            return .init(
                symbol: "powerplug", title: String(localized: "Nothing answers at \(site)"),
                text: isServer
                    ? String(localized: "The page opens by itself once your server starts.")
                    : String(localized: "The site may be down, or this network may block it."),
                kind: isServer ? .server : .site)
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
            return .init(
                symbol: "wifi.slash", title: String(localized: "You’re offline"),
                text: String(localized: "This Mac has no connection, so \(site) can’t be reached."))
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return .init(
                symbol: "questionmark.circle", title: String(localized: "There’s no site at \(site)"),
                text: String(localized: "Check the address for a typing mistake."))
        case NSURLErrorTimedOut:
            return .init(
                symbol: "hourglass", title: String(localized: "\(site) took too long to answer"),
                text: String(localized: "It may be busy, or the connection slow."))
        case NSURLErrorServerCertificateHasBadDate:
            let text = String(
                localized:
                    "Its owner may have forgotten to renew it. Until they do, nothing proves that this is \(site).")
            return .init(
                symbol: "lock.open", title: String(localized: "This site’s certificate has expired"), text: text,
                kind: .certificate)
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorServerCertificateNotYetValid:
            return .init(
                symbol: "lock.open", title: String(localized: "This site’s certificate can’t be checked"),
                text: String(
                    localized: "Someone may be pretending to be \(site). A server of your own often shows this too."),
                kind: .certificate)
        default:
            return .init(
                symbol: "exclamationmark.triangle", title: String(localized: "Can’t open this page"),
                text: error.localizedDescription)
        }
    }
    static var crashes: Self {
        .init(
            symbol: "exclamationmark.triangle", title: String(localized: "This page keeps crashing"),
            text: String(localized: "It quit three times within a minute."))
    }
}

struct PageTroubleView: View {
    struct Way: Identifiable {
        let title: String, go: () -> Void
        var id: String { title }
    }
    let trouble: PageTrouble, ways: [Way]

    var body: some View {
        VStack(spacing: Metrics.blockGap) {
            Image(systemName: trouble.symbol).font(.symbol(Metrics.iconHero).weight(.light))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
            VStack(spacing: Metrics.gapWide) {
                Text(verbatim: trouble.title).font(.ui(TextSize.title, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: trouble.text).font(.ui(TextSize.reading)).foregroundStyle(.secondary)
                    .lineSpacing(Metrics.readingGap)
            }
            .multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: Metrics.pageNarrow)
            HStack(spacing: Metrics.gapWide) {
                ForEach(ways) { Button($0.title, action: $0.go).buttonStyle(BarButtonStyle()) }
            }
        }
        .padding(.horizontal, Metrics.sheetInset)
        .offset(y: -Metrics.emptyLift).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .cardGround))
    }
}

/// Scrolling over it is the page's: a swipe goes back, or to the agents, from here too.
final class PageTroubleHost: NSHostingView<PageTroubleView> {
    weak var web: NSView?
    override func scrollWheel(with event: NSEvent) { web?.scrollWheel(with: event) }
}

extension BrowserTab {
    /// Puts it over the page, or takes it away. A page that an agent has out of view gets it once it is back
    /// (`placeWeb`).
    func show(_ trouble: PageTrouble?) {
        let cover = meter.cover, was = cover.trouble
        (cover.trouble, cover.says) = (nil, trouble)
        was?.removeFromSuperview()
        web.setAccessibilityHidden(trouble != nil)
        guard let trouble, park == nil, let stage = web.superview else { return }
        let view = PageTroubleHost(rootView: PageTroubleView(trouble: trouble, ways: ways(out: trouble)))
        view.web = web
        view.sizingOptions = []
        view.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(view, positioned: .above, relativeTo: web)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: web.topAnchor), view.bottomAnchor.constraint(equalTo: web.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: web.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: web.trailingAnchor)
        ])
        cover.trouble = view
        if was == nil { view.fadeIn() }
    }

    /// The safe way out comes first. A tab with nothing behind it closes instead of going back.
    func ways(out trouble: PageTrouble) -> [PageTroubleView.Way] {
        func way(_ title: String, _ go: @escaping (BrowserTab) -> Void) -> PageTroubleView.Way {
            .init(title: title) { [weak self] in self.map(go) }
        }
        switch trouble.kind {
        case .site: return [way(String(localized: "Try Again")) { $0.reloadPage() }]
        case .server: return [way(String(localized: "Try Now")) { $0.reloadPage() }]
        case .certificate where agent: return [way(String(localized: "Try Again")) { $0.reloadPage() }]
        case .certificate:
            let safe =
                canGoBack || home?.opener(of: self) != nil
                ? way(String(localized: "Go Back")) { $0.goBack() }
                : way(String(localized: "Close Tab")) { tab in
                    if let home = tab.home { home.close(tab) } else { tab.app.workbench.closeTab(uri: tab.uri) }
                }
            return [safe, way(String(localized: "Open Anyway")) { $0.openAnyway() }]
        }
    }
}
