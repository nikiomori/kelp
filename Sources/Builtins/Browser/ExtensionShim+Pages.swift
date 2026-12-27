// The shim's second part: what WebKit does otherwise than Chrome in an extension's own pages and in its scripts on the
// web's.
import Foundation

extension ExtensionShim {
    static let pagesName = "kelp-pages.js"
    /// At the start of the background part, of the extension's pages and of its scripts in web pages.
    static let pages = #"""
        (() => {
            // Newer than WebKit's: how code says what it puts away once done. Bitwarden lets nobody in without them.
            for (const name of ['dispose', 'asyncDispose']) if (!Symbol[name])
                Object.defineProperty(Symbol, name, { value: Symbol.for(`Symbol.${name}`) });
            // WebKit looks for who listens through `browser` at each message; Proton Pass puts an empty one there. It
            // stays configurable, or a script's own `const browser` would be a mistake.
            const own = globalThis.browser;
            if (own?.runtime) try {
                Object.defineProperty(globalThis, 'browser', { get: () => own, set() {}, configurable: true });
            } catch {}
            if (typeof document !== 'undefined' && !globalThis.requestIdleCallback) {
                globalThis.requestIdleCallback = tell =>
                    setTimeout(() => tell({ didTimeout: false, timeRemaining: () => 10 }), 1);
                globalThis.cancelIdleCallback = id => clearTimeout(id);
            }
        })();
        """#
}
