import WebKit

extension WKWebViewConfiguration {
    /// How every web view of Kelp's is set up. All share what runs their processes: with one of its own each waited for
    /// macOS to write it down (`IORegisterForSystemPower`), on the main thread, and that can take 15 seconds.
    package static func pooled() -> WKWebViewConfiguration {
        let setup = WKWebViewConfiguration()
        setup.sharePool()
        return setup
    }
    /// For a setup WebKit made: what an extension's own pages start from.
    package func sharePool() {
        setValue(Self.pool, forKey: "processPool")   // by name: Apple calls it deprecated, and it does this still
    }
    private static let pool = WKWebViewConfiguration().value(forKey: "processPool")
}
