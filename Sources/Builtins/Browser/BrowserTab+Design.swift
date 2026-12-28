// A browser tab's Design Mode, which sends the element the user clicks on the page, or drags onto a chat
// (BrowserPart.swift), to an agent, with a picture and the element's source.
import AppKit
import Core
import DesignKit
import KelpKit
import UniformTypeIdentifiers
import WebKit

extension BrowserTab {
    // MARK: Design Mode
    /// Closes the tab. The click watch goes with it, because a tab closed in Design Mode would otherwise leave it on
    /// every click, and a recording under way is saved. A page that holds something not saved may stay (`mayLeave`).
    func close() async -> Bool {
        guard await mayLeave() else { return false }
        if let monitor = clickWatch {
            NSEvent.removeMonitor(monitor)
            clickWatch = nil
        }
        if recording != nil { saveRecording() }
        resting.cancel()
        takeBackNews()
        leavePark()
        AgentPages.of(app).closed(pageId)
        stopWatchingUser()
        return true
    }

    @objc func toggleDesign() {
        designOn.toggle()
        designButton.isOn = designOn
        // Watch the user's own clicks on the page as AppKit sees them, because a page can post a message without a
        // click but can't make a real click.
        if designOn, clickWatch == nil {
            let held: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            clickWatch = NSEvent.addLocalMonitorForEvents(matching: held) { [weak self] event in
                guard let self else { return event }
                return designMouse(event)
            }
        } else if !designOn, let monitor = clickWatch {
            NSEvent.removeMonitor(monitor)
            clickWatch = nil
            press = nil
        }
        web.evaluateJavaScript(
            designOn ? Self.designJS(accent: .themeAccent) : "window.__kelpOff && window.__kelpOff()")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "kelpWatch" {
            note(message)
            return
        }
        if message.name == LinkLine.handler { return linkLine.show(message.body as? String ?? "") }
        if message.name == PageSpot.handler {
            (web as? BrowserWeb)?.spot = PageSpot(message.body, isFramed: !message.frameInfo.isMainFrame)
            return
        }
        if message.name == SiteLooks.handler { return hide(message.body) }
        if message.name == PageMeter.handler { return noteReading(message) }
        if #available(macOS 15.4, *), message.name == Self.storeHandler { return addFromStore() }
        // Any site can post to this handler, so only one message counts for each click the user made while Design Mode
        // is on.
        guard designOn, message.frameInfo.isMainFrame, clicks.take(), let element = message.body as? [String: Any]
        else { return }
        Task {
            var image: NSImage?
            do { image = try await picture(of: element) } catch { NSLog("No picture of the element: %@", "\(error)") }
            sendDesign(element, image: image)   // without one, the rest goes
        }
    }

    /// Writes the image as a PNG at `path`, or to a temporary file named after `kind` when `path` is nil. Returns the
    /// path, or nil when the file couldn't be written. `write` encodes and writes it in a detached task, off the main
    /// thread, because a Retina page's PNG takes a while.
    static func savePNG(
        _ image: NSImage?, kind: String, to path: String? = nil,
        write: @escaping @Sendable (CGImage, URL) -> Bool = writePNG
    ) async -> String? {
        guard let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let url =
            path.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(
                "kelp-\(kind)-\(UUID().uuidString.prefix(6)).png")
        return await Task.detached { write(picture, url) ? url.path : nil }.value
    }

    nonisolated static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file)
    }

    /// Cleans a field the page wrote for the draft: one short line, with nothing that ends Kelp's framing (a fence, a
    /// backtick).
    nonisolated static func pageText(_ value: Any?, most: Int = 200) -> String {
        String((value as? String ?? "").filter { !$0.isNewline && $0 != "`" }.prefix(most))
    }

    /// Returns the element's markup as the page gave it, changed so that it can't close its fence.
    nonisolated static func pageMarkup(_ value: Any?) -> String {
        String((value as? String ?? "").prefix(4000)).replacingOccurrences(of: "```", with: "`\u{200B}``")
    }

    private func sendDesign(_ element: [String: Any], image: NSImage?) {
        // ⇧: the element as a picture, to paste into a mark's note on an artifact as its example (Claude Design's
        // web capture).
        if element["shift"] as? Bool == true, let image {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            return Banner.show(
                String(localized: "Copied as a picture: paste it into a mark’s note to make it the example"))
        }
        Task { sendDesign(element, shot: await Self.savePNG(image, kind: "design") ?? "") }
    }

    /// What the agent gets about an element. `workspace` is the one its source is in.
    func designText(_ element: [String: Any], shot: String, address: String, in workspace: String?) -> String {
        let styles = (element["styles"] as? [String: String] ?? [:]).filter {
            !$0.value.isEmpty && $0.value != "none" && $0.value != "normal"
        }
        .sorted { $0.key < $1.key }.prefix(80).map {
            "  \(Self.pageText($0.key, most: 60)): \(Self.pageText($0.value));"
        }.joined(separator: "\n")
        let source = source(of: element, in: workspace), component = Self.pageText(element["component"])
        // The address comes from Kelp's own reading of the page, not from what the page posted.
        return """
            Design change for the element `\(Self.pageText(element["selector"]))` on \(address):
            \(source.isEmpty ? "" : "Source: \(source)\(component.isEmpty ? "" : " (component \(component))")\n")
            ```html
            \(Self.pageMarkup(element["html"]))
            ```
            Computed styles:
            ```css
            \(styles)
            ```
            \(shot.isEmpty ? "" : "Screenshot: \(shot)\n")
            Change:\u{20}
            """
    }

    private func sendDesign(_ element: [String: Any], shot: String) {
        let workspace = app.workbench.workspaceId, source = source(of: element, in: workspace)
        let msg = designText(element, shot: shot, address: web.url?.absoluteString ?? "", in: workspace)
        if element["alt"] as? Bool == true {
            copyText(msg)
            Banner.show(
                source.isEmpty
                    ? String(localized: "Element details copied")
                    : String(localized: "Copied \(source) and the element’s details"))
            return
        }
        guard let sid = app.workbench.lastSession else {
            copyText(msg)
            Banner.show(
                String(localized: "No agent on this screen — the element details were copied to the clipboard."))
            return
        }
        send(msg, to: sid)
    }

    /// The page wrote most of `text` (html, styles, selector), so it goes in as a draft the user reads and sends, never
    /// with Enter. The daemon types it as plain text (`typeable`, with no escapes or control keys).
    func send(_ text: String, to session: String) {
        Task { await app.call(SessionSend(id: session, text: text, enter: false)) }
        app.workbench.focus(session: session)
    }

    /// Turns a dev server's absolute path into the path the workspace sees (`src/App.tsx:12`). Other paths stay as
    /// they are.
    private func source(of element: [String: Any], in workspace: String?) -> String {
        var path = Self.pageText(element["source"]).replacingOccurrences(of: "file://", with: "")
        if let root = app.worktree(workspace)?.path {
            for prefix in [root, (root as NSString).resolvingSymlinksInPath] {
                path = Paths.relative(path, to: prefix) ?? path
            }
        }
        return path
    }

    /// Where the element's component is written, read from what dev builds leave on DOM nodes: Svelte's
    /// `__svelte_meta`, inspector plugins' `data-insp-path` / `data-inspector-*`, React's fiber (`_debugSource`, or
    /// React 19's `_debugStack`), and Vue's `__vueParentComponent.type.__file`. The nearest ancestor that has one wins.
    static let sourceJS = """
        const __kelpSource = el => {
          const strip = u => u.replace(/^https?:\\/\\/[^/]+\\//, '').replace(/\\?[^:]*/, '').replace(/^@fs\\//, '/');
          for (let n = el; n && n.nodeType === 1; n = n.parentElement) {
            const sv = n.__svelte_meta && n.__svelte_meta.loc;
            if (sv) return {source: sv.file + ':' + sv.line};
            const ip = n.getAttribute && n.getAttribute('data-insp-path');
            if (ip) { const p = ip.split(':'); return {source: p[0] + ':' + p[1]}; }
            const rp = n.getAttribute && n.getAttribute('data-inspector-relative-path');
            if (rp) return {source: rp + ':' + (n.getAttribute('data-inspector-line') || 1)};
            const fk = Object.keys(n).find(k => k.startsWith('__reactFiber$') || k.startsWith('__reactInternalInstance$'));
            if (fk) {
              let component = null;
              for (let f = n[fk]; f; f = f.return) {
                if (!component && typeof f.type === 'function') component = f.type.displayName || f.type.name || null;
                if (f._debugSource) return {source: f._debugSource.fileName + ':' + f._debugSource.lineNumber, component};
                const st = f._debugStack && f._debugStack.stack;
                if (st) {
                  const line = st.split('\\n').map(l => (l.match(/at (?:(\\S+) \\()?(https?:\\/\\/\\S+?):(\\d+):\\d+\\)?$/) || []))\
        .find(m => m[2] && !/node_modules|react-dom|react\\.|jsx-dev-runtime/.test(m[2]));
                  if (line) return {source: strip(line[2]) + ':' + line[3], component: component || line[1] || null};
                }
              }
              if (component) return {component};
            }
            const vf = n.__vueParentComponent && n.__vueParentComponent.type;
            if (vf && vf.__file) return {source: vf.__file, component: vf.__name || vf.name || null};
          }
          return {};
        };
        """

    /// Returns the overlay script in the system's accent colour, because the page has no other way to know it.
    static func designJS(accent: NSColor) -> String {
        designScript.replacingOccurrences(of: "ACCENT", with: accent.hexString)
    }
    private static let designScript =
        sourceJS + """
            (() => { if (window.__kelp) return; window.__kelp = true;
             const box = document.createElement('div');
             box.style.cssText = 'position:fixed;pointer-events:none;border:2px solid ACCENT;background:ACCENT1f;z-index:2147483647;border-radius:3px;display:none';
             const tag = document.createElement('div');
             tag.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;background:ACCENT;color:#fff;font:11px -apple-system;padding:2px 6px;border-radius:4px;display:none';
             document.documentElement.append(box, tag);
             let down = null, faded = null;
             const press = e => { down = e.target; };
             const outline = el => { const r = el.getBoundingClientRect();
               Object.assign(box.style, {left: r.left+'px', top: r.top+'px', width: r.width+'px', height: r.height+'px', display: 'block'});
               tag.textContent = el.tagName.toLowerCase() + (el.classList.length ? '.' + [...el.classList].slice(0,2).join('.') : '')\
             + '  ' + Math.round(r.width) + '×' + Math.round(r.height);
               Object.assign(tag.style, {left: r.left+'px', top: Math.max(0, r.top-20)+'px', display: 'block'}); };
             const move = e => outline(faded ? down : e.target);
             const path = n => { if (!n || n.nodeType !== 1) return ''; if (n.id) return '#' + n.id;
               let s = n.tagName.toLowerCase(); if (n.classList.length) s += '.' + [...n.classList].slice(0,3).join('.');
               const p = n.parentElement; if (!p) return s; const sib = [...p.children].filter(c => c.tagName === n.tagName);
               if (sib.length > 1) s += ':nth-of-type(' + (sib.indexOf(n)+1) + ')'; return path(p) + ' > ' + s; };
             const part = el => { const r = el.getBoundingClientRect(), cs = getComputedStyle(el);
               const keys = ['display','position','width','height','margin','padding','color','background-color','font-family','font-size','font-weight',\
            'line-height','border','border-radius','gap','flex-direction','justify-content','align-items','grid-template-columns','box-shadow','opacity'];
               const styles = {}; keys.forEach(k => styles[k] = cs.getPropertyValue(k));
               const src = __kelpSource(el);
               return {selector: path(el), html: el.outerHTML.slice(0, 4000), styles,
                 rect: {x: r.left, y: r.top, w: r.width, h: r.height},
                 url: location.href, source: src.source || null, component: src.component || null}; };
             const click = e => { e.preventDefault(); e.stopPropagation();
               window.webkit.messageHandlers.kelp.postMessage({...part(e.target), alt: e.altKey, shift: e.shiftKey}); };
             const hide = (b, t) => { box.style.visibility = b ? 'hidden' : 'visible';
               tag.style.visibility = t ? 'hidden' : 'visible'; };
             window.__kelpLift = () => { hide(true, true); return down && part(down); };
             window.__kelpLifted = on => { hide(false, on); faded && faded.cancel();
               const dim = [{opacity: 0.55}, {opacity: 0.55}];
               faded = on && down ? down.animate(dim, {duration: 1, fill: 'forwards'}) : null;
               faded && outline(down); };
             document.addEventListener('mousedown', press, true);
             document.addEventListener('mousemove', move, true); document.addEventListener('click', click, true);
             window.__kelpOff = () => { document.removeEventListener('mousedown', press, true); faded && faded.cancel();
               delete window.__kelpLift; delete window.__kelpLifted;
               document.removeEventListener('mousemove', move, true); document.removeEventListener('click', click, true);
               box.remove(); tag.remove(); window.__kelp = false; };
            })();
            """
}

/// Tracks the user's clicks on the page in Design Mode. Each click lets one element's message through, within a second
/// of the click.
struct DesignClicks {
    private var at: Date?
    mutating func note(_ now: Date = Date()) { at = now }
    mutating func take(_ now: Date = Date()) -> Bool {
        defer { at = nil }
        return at.map { now.timeIntervalSince($0) < 1 } ?? false
    }
}
