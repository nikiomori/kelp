// Clearing what the user's browsing left on this Mac: one sheet for all of it, from Settings and the closed tabs' menu.
import AppKit
import DesignKit
import KelpKit
import WebKit

/// How far back it goes.
enum ClearPeriod: CaseIterable {
    case hour, today, week, everything

    var name: String {
        switch self {
        case .hour: String(localized: "The last hour")
        case .today: String(localized: "Today")
        case .week: String(localized: "The last 7 days")
        case .everything: String(localized: "Everything")
        }
    }
    func start(now: Date = .now, calendar: Calendar = .current) -> Date {
        switch self {
        case .hour: now - 3600
        case .today: calendar.startOfDay(for: now)
        case .week: now - 7 * 24 * 3600
        case .everything: .distantPast
        }
    }
}

/// The sheet. History is ticked and the rest isn't, so a quick clear signs nobody out.
@MainActor
final class ClearSheet: NSObject {
    struct Picks: OptionSet {
        let rawValue: Int
        static let history = Picks(rawValue: 1), cookies = Picks(rawValue: 2), copies = Picks(rawValue: 4)
    }
    let period = NSPopUpButton()
    let boxes = [
        NSButton(checkboxWithTitle: String(localized: "History"), target: nil, action: nil),
        NSButton(checkboxWithTitle: String(localized: "Cookies and site data"), target: nil, action: nil),
        NSButton(checkboxWithTitle: String(localized: "Saved copies of pages"), target: nil, action: nil)
    ]
    let alert = NSAlert(
        question: String(localized: "Clear browsing data"), action: String(localized: "Clear"), destructive: true)

    override init() {
        super.init()
        period.addItems(withTitles: ClearPeriod.allCases.map(\.name))
        let since = NSTextField(labelWithString: String(localized: "From (a time)", defaultValue: "From"))
        let from = NSStackView(views: [since, period])
        let notes = [
            String(localized: "Pages gone to and closed tabs"), String(localized: "Signs you out, and agents too"),
            String(localized: "They load slower once")
        ]
        let rows = zip(boxes, notes).map { box, words in
            (box.target, box.action, box.state) = (self, #selector(ticked), box === boxes[0] ? .on : .off)
            box.setAccessibilityHelp(words)
            let note = NSTextField(labelWithString: words)
            (note.font, note.textColor) = (.ui(TextSize.caption), .secondaryLabelColor)
            let row = NSStackView.column([box, note], spacing: Metrics.lineGap)
            // Under the box's words.
            let start = box.cell?.titleRect(forBounds: NSRect(origin: .zero, size: box.fittingSize)).minX ?? 0
            note.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: start).isActive = true
            return row
        }
        let all = NSStackView.column([from] + rows, spacing: Metrics.gapWide)
        alert.accessoryView = accessory(all, width: Metrics.popoverWidth)
    }
    @objc private func ticked() { alert.buttons.first?.isEnabled = !picks.isEmpty }

    var picks: Picks {
        let all: [Picks] = [.history, .cookies, .copies]
        return Picks(zip(all, boxes).filter { $1.state == .on }.map(\.0))
    }

    static func ask(_ app: AppModel) async {
        let sheet = ClearSheet()
        guard await runSheet(sheet.alert) == .alertFirstButtonReturn else { return }
        await clear(sheet.picks, since: ClearPeriod.allCases[sheet.period.indexOfSelectedItem].start(), in: app)
    }

    static func clear(_ picks: Picks, since start: Date, in app: AppModel) async {
        if picks.contains(.history) { BrowserHistory.clear(since: start, in: app) }
        if picks.contains(.cookies) { await clearSites(since: start) }
        if picks.contains(.copies) {
            for store in await stores { await store.removeData(ofTypes: copies, modifiedSince: start) }
        }
    }

    private static let copies: Set = [
        WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeOfflineWebApplicationCache
    ]
    /// The one every profile shares, and each profile's and space's own.
    private static var stores: [WKWebsiteDataStore] {
        get async {
            [.default()]
                + (await WKWebsiteDataStore.allDataStoreIdentifiers).map { WKWebsiteDataStore(forIdentifier: $0) }
        }
    }
    private static func clearSites(since start: Date) async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes().subtracting(copies)
        for store in await stores {
            func sites() async -> Set<String> { Set(await store.dataRecords(ofTypes: types).map(\.displayName)) }
            let before = await sites()
            await store.removeData(ofTypes: types, modifiedSince: start)
            // Who was signed in is forgotten with the last a site kept.
            let gone = before.subtracting(await sites())
            await BrowserTab.signIns(in: store) {
                try await $0.signedOut { origin in
                    start == .distantPast
                        || URL(string: origin)?.host.map { host in gone.contains { BrowserTab.covers($0, host) } }
                            == true
                }
            }
        }
    }
}
