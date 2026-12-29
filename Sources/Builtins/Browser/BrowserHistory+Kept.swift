import AppKit
import os

// The history as UserDefaults has it.

extension BrowserHistory {
    private static let keys = (urls: "browser.history", titles: "browser.historyTitles", times: "browser.historyTimes")
    static let writes = DispatchQueue(label: "dev.kelp.browser-history", qos: .utility)
    /// The newest that isn't written yet.
    private static let unwritten = OSAllocatedUnfairLock<Pages?>(initialState: nil)

    /// The history to hold: Kelp quits once the last of it is written.
    static func opened(_ center: NotificationCenter = .default) -> Pages {
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in finish() }
        return kept()
    }
    static func kept() -> Pages {
        let defaults = UserDefaults.standard
        return Pages(
            urls: defaults.stringArray(forKey: keys.urls) ?? [],
            titles: defaults.dictionary(forKey: keys.titles) as? [String: String] ?? [:],
            times: defaults.dictionary(forKey: keys.times) as? [String: Double] ?? [:])
    }
    /// Writes one after the other, and only the last of those that came meanwhile.
    static func write(_ pages: Pages) {
        unwritten.withLock { $0 = pages }
        writes.async {
            guard let pages = unwritten.withLock({ $0.take() }) else { return }
            let defaults = UserDefaults.standard
            defaults.set(pages.times, forKey: keys.times)
            defaults.set(pages.urls, forKey: keys.urls)
            defaults.set(pages.titles, forKey: keys.titles)
        }
    }
    /// Waits for what is being written.
    static func finish() { writes.sync {} }
}
