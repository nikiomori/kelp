// What an extension from Chrome's or Firefox's store asks of the browser and WebKit doesn't have. One missing name
// stops all of its background part, so in Kelp's copy that part, and each of its pages, starts with a script that fills
// these in and says the extension is in the browser it was made for: Bitwarden's hangs when it is told it is in Safari.
import Core
import Foundation

enum ExtensionShim {
    static let name = "kelp-shim.js"
    /// Adds only what isn't there, so what WebKit learns later is WebKit's, and changes a few calls it refuses as a
    /// whole for one part it doesn't know.
    /// Limit: a notification an extension wants to show isn't shown.
    static let script = #"""
        // WebKit makes a part of the API anew once nothing holds it, without what was added to it.
        const held = globalThis.kelpHeld = [navigator];
        for (const api of new Set([globalThis.chrome, globalThis.browser])) {
            if (!api) continue;
            const add = (on, name, value) => {
                if (!on || on[name] !== undefined) return;
                try { on[name] = value; } catch {}
                held.push(on);
            };
            const change = (on, name, how) => {
                const was = on?.[name]?.bind(on);
                if (was) try { on[name] = how(was); held.push(on); } catch {}
            };
            const never = () => ({
                addListener() {}, removeListener() {}, hasListener: () => false, hasListeners: () => false
            });
            const answer = value => (...given) => {
                const last = given.at(-1);
                if (typeof last === 'function') last(value);
                return Promise.resolve(value);
            };
            const refuse = name => (...given) => {
                const last = given.at(-1);
                return typeof last === 'function' ? void last() : Promise.reject(new Error(`Kelp has no ${name}`));
            };
            add(api.scripting, 'ExecutionWorld', { ISOLATED: 'ISOLATED', MAIN: 'MAIN' });
            // A page that changes its address by itself: told by its tab.
            const moved = () => {
                const told = new Map();
                return {
                    addListener(tell) {
                        const hear = (tabId, change) => change.url && tell({
                            tabId, url: change.url, frameId: 0, parentFrameId: -1, timeStamp: Date.now(),
                            transitionType: 'link', transitionQualifiers: []
                        });
                        told.set(tell, hear);
                        api.tabs?.onUpdated?.addListener(hear);
                    },
                    removeListener(tell) {
                        api.tabs?.onUpdated?.removeListener(told.get(tell));
                        told.delete(tell);
                    },
                    hasListener: tell => told.has(tell), hasListeners: () => told.size > 0
                };
            };
            add(api.webNavigation, 'onHistoryStateUpdated', moved());
            for (const name of ['onReferenceFragmentUpdated', 'onCreatedNavigationTarget', 'onTabReplaced'])
                add(api.webNavigation, name, never());
            add(api, 'notifications', {
                create: answer('kelp'), update: answer(false), clear: answer(false), getAll: answer({}),
                getPermissionLevel: answer('denied'), onClicked: never(), onClosed: never(),
                onButtonClicked: never(), onShowSettings: never(), onPermissionLevelChanged: never()
            });
            add(api, 'idle', {
                queryState: answer('active'), setDetectionInterval() {}, getAutoLockDelay: answer(0),
                onStateChanged: never()
            });
            add(api, 'omnibox', {
                setDefaultSuggestion() {}, onInputStarted: never(), onInputChanged: never(),
                onInputEntered: never(), onInputCancelled: never(), onDeleteSuggestion: never()
            });
            const kinds = Object.fromEntries([
                'main_frame', 'sub_frame', 'stylesheet', 'script', 'image', 'font', 'object', 'xmlhttprequest',
                'ping', 'csp_report', 'media', 'websocket', 'other'
            ].map(kind => [kind.toUpperCase(), kind]));
            add(api.declarativeNetRequest, 'ResourceType', kinds);
            add(api.webRequest, 'ResourceType', kinds);
            for (const step of [
                'BeforeRequest', 'BeforeSendHeaders', 'SendHeaders', 'HeadersReceived', 'AuthRequired',
                'ResponseStarted', 'BeforeRedirect', 'Completed', 'ErrorOccurred'
            ]) {
                add(api.webRequest, `On${step}Options`, {
                    BLOCKING: 'blocking', ASYNC_BLOCKING: 'asyncBlocking', REQUEST_BODY: 'requestBody',
                    REQUEST_HEADERS: 'requestHeaders', RESPONSE_HEADERS: 'responseHeaders',
                    EXTRA_HEADERS: 'extraHeaders'
                });
                // It tells nothing of sockets, and refuses who asks for them too.
                change(api.webRequest?.[`on${step}`], 'addListener', listen => (hear, which, ...more) =>
                    listen(hear, { ...which, urls: which?.urls?.filter(url => !/^wss?:/.test(url)) }, ...more));
            }
            const rules = api.declarativeNetRequest;
            const names = (...all) => Object.fromEntries(
                all.map(name => [name.replace(/[A-Z]/g, big => '_' + big).toUpperCase(), name]));
            add(rules, 'RuleActionType', names(
                'block', 'redirect', 'allow', 'upgradeScheme', 'modifyHeaders', 'allowAllRequests'));
            add(rules, 'DomainType', names('firstParty', 'thirdParty'));
            add(rules, 'HeaderOperation', names('append', 'set', 'remove'));
            add(rules, 'RequestMethod', names(
                'connect', 'delete', 'get', 'head', 'options', 'patch', 'post', 'put', 'other'));
            add(rules, 'UnsupportedRegexReason', names('syntaxError', 'memoryLimitExceeded'));
            // Single rules of an extension's own lists turned off: none are, and none can be.
            add(rules, 'getDisabledRuleIds', answer([]));
            add(rules, 'updateStaticRules', answer());
            add(rules, 'getAvailableStaticRuleCount', answer(30000));
            // One rule WebKit can't take would lose all that came with it: that one is left out.
            const without = update => (given, tell) => {
                const attempt = async rules => {
                    try { return await update(rules ? { ...given, addRules: rules } : given); } catch (error) {
                        const id = /rule with id (\d+) is invalid/i.exec(error)?.[1];
                        const rest = rules?.filter(rule => String(rule.id) !== id);
                        if (!rest || rest.length === rules.length) throw error;
                        return attempt(rest);
                    }
                };
                const done = attempt(given?.addRules);
                return typeof tell === 'function' ? void done.then(tell) : done;
            };
            for (const name of ['updateSessionRules', 'updateDynamicRules']) change(rules, name, without);
            add(api.storage, 'managed', {
                get: answer({}), getBytesInUse: answer(0), getKeys: answer([]), onChanged: never()
            });
            // A permission WebKit doesn't know is one the extension doesn't have and can't be given, not a mistake.
            const known = ask => (asked, tell) => {
                const no = error => {
                    if (/not a valid permission/.test(error)) return false;
                    throw error;
                };
                let told;
                try { told = Promise.resolve(ask(asked)).catch(no); } catch (error) {
                    told = new Promise(done => done(no(error)));
                }
                return typeof tell === 'function' ? void told.then(tell, () => tell(false)) : told;
            };
            for (const name of ['contains', 'request']) change(api.permissions, name, known);
            add(api.runtime, 'OnInstalledReason', {
                INSTALL: 'install', UPDATE: 'update', CHROME_UPDATE: 'chrome_update',
                SHARED_MODULE_UPDATE: 'shared_module_update'
            });
            add(api.runtime, 'onUpdateAvailable', never());
            add(api.runtime, 'onSuspend', never());
            add(api.runtime, 'setUninstallURL', answer());
            add(api.runtime, 'requestUpdateCheck', answer({ status: 'no_update' }));
            add(api, 'management', {});
            add(api.management, 'getSelf', answer({ installType: 'normal' }));
            add(api.management, 'getAll', answer([]));
            for (const name of ['onEnabled', 'onDisabled', 'onInstalled', 'onUninstalled'])
                add(api.management, name, never());
            // The browser's own switches (its password saving, …), which stay as they are.
            const kept = {
                get: answer({ value: false, levelOfControl: 'not_controllable' }), set: answer(), clear: answer(),
                onChange: never()
            };
            const switches = new Proxy({}, { get: () => kept });
            add(api, 'privacy', { services: switches, network: switches, websites: switches });
            add(api, 'downloads', {
                download: refuse('downloads for extensions'), search: answer([]), onCreated: never(),
                onChanged: never(), onErased: never()
            });
            add(api.permissions, 'addHostAccessRequest', answer());
            add(api.permissions, 'removeHostAccessRequest', answer());
            // Its popup is no tab: WebKit names the page behind it, and Proton Pass then lays itself out as a tab.
            const inPopup = () => {
                try { return api.extension.getViews({ type: 'popup' }).includes(globalThis); } catch { return false; }
            };
            change(api.tabs, 'getCurrent', get => tell => {
                const tab = Promise.resolve(get()).then(tab => inPopup() ? undefined : tab ?? undefined);
                return typeof tell === 'function' ? void tab.then(tell) : tab;
            });
            add(api.action, 'getUserSettings', answer({ isOnToolbar: true }));
        }
        // A background worker that reads anything of a page getViews gives it takes the process down, its pages with it
        // (Bitwarden's reads them every ten seconds). In Chrome it has no getViews, and asks what is open. WebKit gives
        // its own whatever is put in its place, so the worker gets a `chrome` without it.
        // Limit: `browser` still has it, for WebKit finds who listens through that one.
        if (typeof document === 'undefined' && globalThis.chrome?.extension) {
            const { runtime, tabs, extension } = chrome;
            const contexts = async which => [
                ...(extension.getViews?.({ type: 'popup' }) ?? []).map(() => ({ contextType: 'POPUP', tabId: -1 })),
                ...(await tabs.query({})).filter(tab => tab.url?.startsWith(runtime.getURL(''))).map(tab => ({
                    contextType: 'TAB', tabId: tab.id, windowId: tab.windowId, documentUrl: tab.url
                }))
            ].filter(one => which?.contextTypes?.includes(one.contextType) ?? true);
            runtime.getContexts ??= (which, tell) =>
                typeof tell === 'function' ? void contexts(which).then(tell) : contexts(which);
            const without = new Proxy(extension, { get: (on, key) => key === 'getViews' ? undefined : on[key] });
            const value = new Proxy(chrome, { get: (on, key) => key === 'extension' ? without : on[key] });
            Object.defineProperty(globalThis, 'chrome', { value, configurable: true, writable: true });
        }
        // WebKit runs a background worker on the main thread, and there a socket waits for the main thread to open it:
        // for ever, with the extension's windows (Bitwarden's, once signed in). It gets one that finds no server.
        // Limit: a background worker hears nothing live from its server, only what it asks for.
        if (typeof document === 'undefined' && globalThis.WebSocket) {
            const states = { CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3 };
            globalThis.WebSocket = class WebSocket extends EventTarget {
                readyState = 0; bufferedAmount = 0; protocol = ''; extensions = ''; binaryType = 'blob';
                onopen = null; onmessage = null; onerror = null; onclose = null;
                constructor(url) {
                    super();
                    this.url = String(url);
                    setTimeout(() => {
                        this.readyState = states.CLOSED;
                        for (const event of [new Event('error'), new CloseEvent('close', { code: 1006 })]) {
                            this[`on${event.type}`]?.(event);
                            this.dispatchEvent(event);
                        }
                    });
                }
                send() { throw new DOMException('The socket is not open', 'InvalidStateError'); }
                close() {}
            };
            Object.assign(globalThis.WebSocket, states);
            Object.assign(globalThis.WebSocket.prototype, states);
        }
        """#

    /// The browser an extension was made for, as that names itself. Chrome's store writes its address in each manifest.
    static func browser(_ manifest: [String: Any]) -> String {
        let own = manifest["browser_specific_settings"] ?? manifest["applications"]
        let fromChrome = (manifest["update_url"] as? String)?.contains("google.com") == true
        return !fromChrome && (own as? [String: Any])?["gecko"] != nil
            ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:\(version)) Gecko/20100101 Firefox/\(version)"
            : "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/\(version).0.0 Safari/537.36"
    }
    static let version = "140.0"

    private static let tag = "<script src=\"/\(name)\"></script>"
    /// A page with the script first in its head. One without a head keeps its doctype before it, which says how it is
    /// laid out.
    static func begun(_ page: String) -> String {
        let place =
            page.firstMatch(of: #/<head(\s[^>]*)?>/#.ignoresCase())?.range
            ?? page.firstMatch(of: #/<!doctype[^>]*>/#.ignoresCase())?.range
        var page = page
        page.insert(contentsOf: tag, at: place?.upperBound ?? page.startIndex)
        return page
    }

    /// Puts the scripts at the start of the extension in this folder: of its background part, of each of its pages and
    /// of what it runs in web pages. One that has them, from an earlier Kelp too, gets those of now.
    static func add(to folder: URL) throws {
        let file = folder.appendingPathComponent("manifest.json")
        let read = try JSONSerialization.jsonObject(with: Data(contentsOf: file), options: [.json5Allowed])
        guard var manifest = read as? [String: Any] else { return }
        let start = """
            Object.defineProperty(navigator, 'userAgent', { get: () => '\(browser(manifest))', configurable: true });

            """
        // In a block, so its names aren't those of the page's other scripts.
        let now = pages + "\n" + start + "{\n" + script + "\n}", kept = folder.appendingPathComponent(name)
        let before =
            FileManager.default.fileExists(atPath: kept.path) ? try String(contentsOf: kept, encoding: .utf8) : nil
        guard before != now else { return }
        try pages.write(to: folder.appendingPathComponent(pagesName), atomically: true, encoding: .utf8)
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        for case let page as URL in files ?? .init() where ["html", "htm"].contains(page.pathExtension) {
            // One in another encoding (a licence) is left as it is.
            guard let text = String(data: try Data(contentsOf: page), encoding: .utf8), !text.contains(tag) else {
                continue
            }
            try begun(text).write(to: page, atomically: true, encoding: .utf8)
        }
        if let scripts = manifest["content_scripts"] as? [[String: Any]] {
            manifest["content_scripts"] = scripts.map(withPages)
        }
        var background = manifest["background"] as? [String: Any] ?? [:]
        if let own = background["service_worker"] as? String {
            let to = folder.appendingPathComponent(own), isModule = background["type"] as? String == "module"
            guard Paths.inside(to.path, folder.path) else { throw CocoaError(.fileReadInvalidFileName) }
            var code = try String(contentsOf: to, encoding: .utf8)
            let own = { (text: String) in isModule ? "import '/\(name)';\n" : "{\n\(text)\n}\n" }
            for text in [before, now] {
                if let text, code.hasPrefix(own(text)) { code.removeFirst(own(text).count) }
            }
            try (own(now) + code).write(to: to, atomically: true, encoding: .utf8)
        }
        if let own = background["scripts"] as? [String], own.first != name { background["scripts"] = [name] + own }
        if !background.isEmpty { manifest["background"] = background }
        try JSONSerialization.data(
            withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        .write(to: file)
        try now.write(to: kept, atomically: true, encoding: .utf8)   // last: with it there all of the above is done
    }

    /// An entry of `content_scripts` with the pages' script first, but not one that runs as the page's own.
    private static func withPages(_ entry: [String: Any]) -> [String: Any] {
        guard (entry["world"] as? String)?.uppercased() != "MAIN", let own = entry["js"] as? [String],
            own.first != pagesName
        else { return entry }
        return entry.merging(["js": [pagesName] + own]) { $1 }
    }
}
