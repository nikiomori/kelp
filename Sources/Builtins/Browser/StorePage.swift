// The button on an extension's page in a store: the store offers its extensions to its own browser only, so where its
// button is dead (Chrome's) or sends for that browser (Firefox's), Kelp's stands.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

@available(macOS 15.4, *)
extension BrowserTab {
    static let storeHandler = "kelpStore"
    /// Puts Kelp's button in the place of the store's, and again when the store draws its page anew. Runs in Kelp's own
    /// world, and hears only a person's click. With no words, the store's own button is back.
    /// Limit: a store that builds its page in another way leaves the button in the page's bar alone.
    private static let storeButton = """
        const kelp = globalThis.kelpStore ??= {};
        kelp.words = words; kelp.on = on;
        kelp.put ??= () => {
            // Chrome's store keeps the pages gone through in the document, hidden: the title that shows is this one's.
            const title = [...document.querySelectorAll('h1')].find(h => h.checkVisibility());
            const theirs = document.querySelector('.GetFirefoxButton') ?? (title &&
                [...document.querySelectorAll('button[disabled]:not(#kelp-get)')]
                    .find(b => title.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING));
            let mine = document.getElementById('kelp-get');
            if (!kelp.words) {
                mine?.remove();
                if (kelp.hid) kelp.hid.style.display = '';
                return kelp.hid = null;
            }
            if (!theirs) return;
            if (!mine) {
                mine = document.createElement('button');
                mine.id = 'kelp-get';
                mine.addEventListener('click', e => {
                    if (e.isTrusted) webkit.messageHandlers.\(storeHandler).postMessage('');
                });
            }
            if (theirs.nextSibling !== mine) theirs.after(mine);
            if (theirs.style.display !== 'none') theirs.style.display = 'none';
            kelp.hid = theirs;
            const look = 'all: unset; box-sizing: border-box; padding: 10px 24px; border-radius: 20px; ' +
                'font: 500 14px system-ui; text-align: center; white-space: nowrap; color: #fff; ' +
                'background: ' + color + '; cursor: ' + (kelp.on ? 'pointer' : 'default') +
                '; opacity: ' + (kelp.on ? 1 : .6);
            if (kelp.look !== look || !mine.style.cssText) mine.style.cssText = kelp.look = look;
            if (mine.textContent !== kelp.words) mine.textContent = kelp.words;
            if (mine.disabled === kelp.on) mine.disabled = !kelp.on;
        };
        kelp.put();
        if (!kelp.watch) {
            kelp.watch = new MutationObserver(kelp.put);
            kelp.watch.observe(document.documentElement, { childList: true, subtree: true });
        }
        """

    /// Offers the extension whose page this is: in the page, where the store's own button is, and in the page's bar.
    func followStores() {
        guard home != nil, !isPrivate else { return }
        web.configuration.userContentController.add(
            WeakHandler(self), contentWorld: Self.world, name: Self.storeHandler)
        let all = WebExtensions.of(app)
        track(owner: self) { [weak self] in
            Values(ExtensionStores.package(at: self?.page.url), all.coming, all.added, self?.loading)
        } changed: { [weak self] _ in
            self?.showStore()
        }
    }

    private func showStore() {
        let all = WebExtensions.of(app), found = ExtensionStores.package(at: page.url), get = placeBar.get
        let here = found.map { found in all.added.contains { $0.source == found.id } } ?? false
        let coming = found.map { all.coming.contains($0.id) } ?? false
        get.isHidden = found == nil || here
        get.isEnabled = !coming
        let words =
            here
            ? String(localized: "Added to Kelp")
            : coming ? String(localized: "Adding…") : String(localized: "Add to Kelp")
        get.title = words
        get.onClick = { [weak self] in self?.addFromStore() }
        guard found != nil || asked.storeShown, !loading else { return }
        asked.storeShown = found != nil
        web.callAsyncJavaScript(
            Self.storeButton,
            arguments: [
                "words": found == nil ? "" : words, "on": !here && !coming, "color": NSColor.systemBlue.hexString
            ], in: nil, in: Self.world)
    }

    /// Adds the extension whose page this is, asked for in the page or in its bar.
    func addFromStore() {
        guard let found = ExtensionStores.package(at: page.url) else { return }
        Task { await WebExtensions.of(app).add(found) }
    }
}
