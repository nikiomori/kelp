// How large a page is shown (⌘+, ⌘− and ⌘0 in the page), kept for each site on this Mac.
import AppKit
import KelpKit

enum PageZoom {
    static let key = "browser.zoom"
    static let steps: [Double] = [0.5, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2, 2.5, 3]

    /// The next size after `now`: larger for 1, smaller for -1, the page's own for 0.
    static func next(_ now: Double, _ way: Int) -> Double {
        switch way {
        case 1...: steps.first { $0 > now + 0.01 } ?? steps[steps.count - 1]
        case ..<0: steps.last { $0 < now - 0.01 } ?? steps[0]
        default: 1
        }
    }

    /// By site; one shown as it comes has no entry.
    @MainActor static var kept: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Which way a key zooms, or nil when it doesn't. By key code, as a Russian layout sends other letters.
    static func way(_ event: NSEvent) -> Int? {
        switch (event.keyCode, event.modifierFlags.intersection([.command, .shift, .option, .control])) {
        case (24, [.command]), (24, [.command, .shift]), (69, [.command]): 1   // = and the keypad's +
        case (27, [.command]), (78, [.command]): -1
        case (29, [.command]), (82, [.command]): 0
        default: nil
        }
    }
}

extension BrowserTab {
    /// The page's host and port, which its size and look are kept for: `mail` and `docs` of one site have their own.
    var ownHost: String? { page.url.flatMap { SiteIcons.site($0.absoluteString) } }

    func zoom(_ way: Int) {
        guard let site = ownHost else { return NSSound.beep() }
        let next = PageZoom.next(web.pageZoom, way)
        if isPrivate { return web.pageZoom = next }
        PageZoom.kept[site] = next == 1 ? nil : next
        zoomAsKept()
    }

    /// Shows the page as large as its site was last. An agent's page stays as it comes: what it measures would move.
    /// A private one is as it was left until its tab closes.
    func zoomAsKept() {
        guard !agent, !isPrivate, let site = ownHost else { return }
        let kept = PageZoom.kept[site] ?? 1
        if web.pageZoom != kept { web.pageZoom = kept }
    }

    func printPage() {
        guard let window = view.window else { return NSSound.beep() }
        let job = web.printOperation(with: .shared)
        job.view?.frame = web.bounds   // WebKit prints blank sheets from a view with no size
        job.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}
