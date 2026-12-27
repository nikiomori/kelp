import KelpKit
import WebKit

/// Keeps what `kelp browser console | network` show: what the page printed and requested since the agent first drove
/// the tab, or since it opened for an agent's own page. The page's `console`, `fetch` and `XMLHttpRequest` are wrapped
/// in the page's own world, because Kelp's world has its own globals. So the page could post fake entries, but it only
/// fills its own lists.
extension BrowserTab {
    /// Starts keeping the lists, for the next documents and for this one from now on.
    @discardableResult
    func watch() -> AgentDrive {
        if let drive { return drive }
        let made = AgentDrive()
        drive = made
        showAgentBar()
        let uc = web.configuration.userContentController
        uc.add(WeakHandler(self), name: "kelpWatch")
        uc.addUserScript(WKUserScript(source: Self.watchJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web.evaluateJavaScript(Self.watchJS)
        return made
    }

    func note(_ message: WKScriptMessage) {
        guard drive != nil, let entry = message.body as? [String: Any] else { return }
        let text = String((entry["text"] as? String ?? "").prefix(2000))
        if entry["k"] as? String == "start", let id = entry["id"] as? String {
            drive?.started(id)
            return
        }
        if let id = entry["id"] as? String { drive?.inflight[id] = nil }
        if entry["k"] as? String == "net" {
            let status = (entry["status"] as? Int).map { $0 == 0 ? "failed" : String($0) } ?? "failed"
            let ms = (entry["ms"] as? Int).map { ", \($0) ms" } ?? ""
            noteRequest(
                "\(status) \(entry["method"] as? String ?? "GET") \(entry["url"] as? String ?? "") (\(entry["type"] as? String ?? "")\(ms)"
                    + (text.isEmpty ? ")" : ": \(text))"))
            if (entry["status"] as? Int).map({ $0 == 0 || $0 >= 400 }) ?? true {
                noteError("\(entry["method"] as? String ?? "GET") \(entry["url"] as? String ?? "") \(status)")
            }
        } else {
            noteLog("[\(entry["level"] as? String ?? "log")] \(text)")
            if entry["level"] as? String == "error" { noteError(text) }
        }
    }

    func noteLog(_ line: String) {
        if let drive, strayed == nil { AgentDrive.add(line, to: &drive.logs) }
    }
    func noteRequest(_ line: String) {
        if let drive, strayed == nil { AgentDrive.add(line, to: &drive.requests) }
    }

    /// Returns the console or request list as text, and empties it afterwards when `clear` is set.
    func listed(_ console: Bool, clear: Bool) -> String {
        let list = (console ? drive?.logs : drive?.requests) ?? []
        if clear { if console { drive?.logs = [] } else { drive?.requests = [] } }
        return list.isEmpty ? (console ? "No console messages." : "No requests.") : list.joined(separator: "\n")
    }

    static let watchJS = watchJS(["log", "info", "warn", "error", "debug"], to: "kelpWatch")
    /// Tells `handler` what the page prints at `levels`, and its errors and requests.
    static func watchJS(_ levels: [String], to handler: String) -> String {
        #"""
        (() => { if (window.__\#(handler)) return; window.__\#(handler) = true;
        const post = d => { try { window.webkit.messageHandlers.\#(handler).postMessage(d); } catch (_) {} };
        // An error as its kind and message (`TypeError: …`), then its stack without nameless frames (a lone "@" comes
        // from a timer or eval), and no stack when that is all it had.
        const stack = e => String(e.stack || '').split('\n').filter(l => l.trim() && l.trim() !== '@').join('\n');
        const str = v => { if (typeof v === 'string') return v; if (v instanceof Error) return String(v) + (stack(v) ? '\n' + stack(v) : '');
          try { return JSON.stringify(v) ?? String(v); } catch (_) { return String(v); } };
        const log = (level, text) => post({k: 'console', level, text});
        for (const level of \#(levels)) {
          const f = console[level]; console[level] = function (...a) { log(level, a.map(str).join(' ')); return f.apply(this, a); };
        }
        addEventListener('error', e => {
          const t = e.target;
          if (t && t !== window && t.localName) log('error', 'Failed to load <' + t.localName + '> ' + (t.currentSrc || t.src || t.href || ''));
          else if (e.error && stack(e.error)) log('error', str(e.error));
          else log('error', (e.error ? str(e.error) : e.message) + (e.filename && e.filename !== 'undefined' ? ' (' + e.filename + ':' + e.lineno + ')' : ''));
        }, true);
        addEventListener('unhandledrejection', e => log('error', 'Unhandled rejection: ' + str(e.reason)));
        const abs = u => { try { return new URL(u, location.href).href; } catch (_) { return String(u); } };
        // Each call says when it starts, so an action waits for the calls it set off (`AgentDrive.busy`).
        const doc = Math.random().toString(36).slice(2); let seq = 0;
        const start = () => { const id = doc + ++seq; post({k: 'start', id}); return id; };
        const net = (type, method, url, t, status, text, id) =>
          post({k: 'net', type, method, url, status, ms: Math.round(performance.now() - t), text: text || '', id});
        const F = window.fetch;
        if (F) window.fetch = function (input, init) {
          const t = performance.now(), url = abs(input && input.url || input), id = start();
          const method = String(init && init.method || input && input.method || 'GET').toUpperCase();
          return F.apply(this, arguments).then(
            r => { net('fetch', method, r.url || url, t, r.status, '', id); return r; },
            e => { net('fetch', method, url, t, 0, str(e), id); throw e; });
        };
        const X = XMLHttpRequest.prototype, open = X.open, send = X.send;
        X.open = function (m, u) { this.__kelp = {method: String(m).toUpperCase(), url: abs(u)}; return open.apply(this, arguments); };
        X.send = function () {
          const r = this.__kelp, t = performance.now(), id = r && start();
          let dropped = '';   // by the page itself, as a fetch says it
          const done = () => net('xhr', r.method, this.responseURL || r.url, t, this.status, dropped, id);
          if (r) {
            this.addEventListener('abort', () => { dropped = 'AbortError' });
            this.addEventListener('loadend', done);
          }
          return send.apply(this, arguments);
        };
        })();
        """#
    }
}

/// The state that an agent driving a page with `kelp browser` leaves on the page's tab. `BrowserTab.watch()` makes it,
/// so a page only the user browses has none.
@MainActor
final class AgentDrive {
    /// Each list keeps only its last lines, so `while (true) alert()` stays bounded.
    static let keep = 500
    /// When `kelp browser` last acted on this page (read by `BrowserTab.agentAnswers`).
    var drivenAt = Date.distantPast
    /// Whether the user took the agent's page over (with Take Over, or a click or a key in it). While they have it, the
    /// page's questions go to the user, and the agent's commands wait until the page is handed back (`handedBack`).
    var takenOver = false {
        didSet {
            guard !takenOver else { return }
            asked = nil
            for waiting in waiters.values { waiting.resume(returning: true) }
            waiters = [:]
        }
    }
    /// What the agent asked the user to do on the page (`kelp browser ask`), and the session that asked.
    var asked: (text: String, session: String)?
    /// The session that acted on the page last, whose name the strip shows, and what it did (`BrowserTab.step`).
    var driver: String?, lastStep: String?
    /// The subagent that acted on the page last, or nil when it was the agent itself.
    var subagent: String?
    /// When the user last clicked or typed in the page while it was theirs.
    var userAt = Date.distantPast
    private(set) var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    /// Whether the user handed the page back within `seconds`. It is true at once when the agent already has the page.
    func handedBack(within seconds: TimeInterval) async -> Bool {
        guard takenOver else { return true }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiters[id] = continuation
            // A timeout, not a wait for something to be ready.
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                MainActor.assumeIsolated {   // asyncAfter runs on the main queue
                    self.waiters.removeValue(forKey: id)?.resume(returning: false)
                }
            }
        }
    }
    /// How the agent answers the page's next question, as set by `kelp browser dialog` (BrowserDialogs.swift).
    var dialogAnswer: (accept: Bool, text: String?)?
    /// The lines that `kelp browser console | network` print.
    var logs: [String] = [], requests: [String] = []
    /// The page's questions that were answered for the agent, and the files the page downloaded, since the last
    /// action's answer listed them.
    var dialogs: [String] = [], downloads: [String] = []

    /// The element each ref named in the snapshot it came from (`button "Save"`), so the answer to an action on the ref
    /// can name it.
    var names: [String: (number: Int, name: String)] = [:]
    var snapshotNumber = 0, nameDocument = 0
    /// The page's fetch and XHR calls still out, by id, with when each started.
    var inflight: [String: Date] = [:]
    /// Whether a call started in the last 1.5 s is still out, which means what an action set off is still loading.
    var busy: Bool { inflight.values.contains { Date().timeIntervalSince($0) < 1.5 } }

    func started(_ id: String) {
        inflight = inflight.filter { Date().timeIntervalSince($0.value) < 60 }   // calls of a page that left never end
        inflight[id] = Date()
    }

    static func add(_ line: String, to list: inout [String]) {
        list.append(line)
        if list.count > keep { list.removeFirst(list.count - keep) }
    }
}
