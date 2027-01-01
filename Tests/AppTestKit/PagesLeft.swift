import AppKit
import Testing
import WebKit

/// Closes the browser pages an earlier test left, as the next test makes its first. The views of a test's window hold
/// each other past its end, and with them its pages, a process of WebKit's each: after some hundred tests a run held
/// gigabytes, and what was left kept the machine busy. Only in a run that has one test at a time (`--no-parallel`, as
/// CI's): in another, a page may be one of a test that still runs.
@MainActor enum PagesLeft {
    private static let pages = NSMapTable<WKWebView, NSString>.weakToStrongObjects()

    /// Every page is noted, with the test that makes it, as its tab becomes its delegate (`testHome` starts this).
    nonisolated static let closed: Void = {
        let setter = #selector(setter: WKWebView.navigationDelegate)
        guard CommandLine.arguments.contains("--no-parallel"),
            let method = class_getInstanceMethod(WKWebView.self, setter)
        else { return }
        typealias Setter = @convention(c) (WKWebView, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let noting: @convention(block) (WKWebView, AnyObject?) -> Void = { web, delegate in
            MainActor.assumeIsolated { note(web) }   // a view's delegate is set on the main thread
            original(web, setter, delegate)
        }
        method_setImplementation(method, imp_implementationWithBlock(noting))
    }()

    private static func note(_ page: WKWebView) {
        // The browser's pages alone, known by name: the kit is built without the browser.
        guard "\(type(of: page))" == "BrowserWeb", let test = Test.current.map({ "\($0.id)" }) else { return }
        let end = NSSelectorFromString("_close")   // WebKit's own way to end a page and let its process go
        let old = (pages.keyEnumerator().allObjects as? [WKWebView] ?? []).filter {
            pages.object(forKey: $0) as String? != test
        }
        for page in old where page.responds(to: end) {
            page.perform(end)
            pages.removeObject(forKey: page)
        }
        pages.setObject(test as NSString, forKey: page)
    }
}
