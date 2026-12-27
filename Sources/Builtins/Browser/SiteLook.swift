// How a site looks here: the parts of it the user hid, its font, and whether it is always dark. Kept for each site on
// this Mac.
import AppKit
import DesignKit
import KelpKit
import Observation
import WebKit
import os

struct SiteLook: Codable, Equatable {
    /// `page`: the only page it is hidden on, when nothing but its place there tells it from others.
    struct Part: Codable, Equatable {
        let selector: String
        var page: String?
    }
    /// The site's own dark colours, or for one that has none its light ones turned over.
    enum Dark: String, Codable { case own, turned }
    /// By the name a style sheet has for it.
    enum Font: String, Codable, CaseIterable {
        case system = "system-ui", serif = "ui-serif", rounded = "ui-rounded", mono = "ui-monospace"
        var name: String {
            switch self {
            case .system: String(localized: "System")
            case .serif: String(localized: "Serif")
            case .rounded: String(localized: "Rounded")
            case .mono: String(localized: "Monospaced")
            }
        }
    }
    var hidden: [Part] = []
    var dark: Dark?
    var font: Font?
}

@MainActor @Observable
final class SiteLooks {
    static func of(_ app: AppModel) -> SiteLooks { app.part { SiteLooks() } }
    static let key = "browser.looks"
    /// By site; one shown as it comes has no entry.
    var kept: [String: SiteLook] {
        didSet {
            let changed = kept.filter { $0.value != SiteLook() }
            if changed.count < kept.count { return kept = changed }   // which comes here again
            let data = Logger.kelp("browser").attempt("keeping how sites look") { try JSONEncoder().encode(kept) }
            if let data { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }
    @ObservationIgnored private var told: AsyncStream<Never>.Continuation?
    /// Says something about the parts being hidden, in the place of what it said last: they'd pile up over the page.
    fileprivate func tell(_ words: String, action: (title: String, run: @MainActor () -> Void)? = nil) {
        told?.finish()
        let (over, next) = AsyncStream.makeStream(of: Never.self)
        told = next
        Banner.show(words, action: action, until: { for await _ in over {} })
    }
    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        kept =
            data.flatMap { data in
                Logger.kelp("browser").attempt("reading how sites look") {
                    try JSONDecoder().decode([String: SiteLook].self, from: data)
                }
            } ?? [:]
    }

    /// Dresses the page before it is first drawn. A page can't see the script, only its style sheet.
    /// Limit: a site that goes to another page without loading it keeps what was hidden on the one it loaded.
    var script: String {
        let data = Logger.kelp("browser").attempt("telling pages how they look") { try JSONEncoder().encode(kept) }
        return """
            (looks => {
                const look = looks[location.host], here = part => !part.page || part.page === location.pathname;
                const rules = (look?.hidden ?? []).filter(here).map(part => part.selector + '{display:none!important}');
                if (look?.dark === 'turned') rules.push(`\(Self.turned)`);
                if (look?.font) rules.push(`\(Self.words) { font-family: ${look.font} !important }`);
                if (!globalThis.kelpLook && !rules.length) return;
                const sheet = globalThis.kelpLook ??= new CSSStyleSheet();
                sheet.replaceSync(rules.join('\\n'));
                const wear = () => {
                    if (![...document.adoptedStyleSheets].includes(sheet))
                        document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
                };
                wear();
                addEventListener('load', wear, {once: true});   // the page may have put its own in their place
            })(\(data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"))
            """
    }
    /// What has a font for a reason keeps it: code, formulas, and icons, which are letters of a font of their own.
    private static let words = """
        :not(code, pre, kbd, samp, code *, pre *, math, math *, i:empty, [aria-hidden="true"], [class*="icon" i],
            [class*="symbol" i], [class*="katex" i], [class*="katex" i] *)
        """
    /// Turned over twice, pictures are as they were.
    private static let turned = """
        html { filter: invert(1) hue-rotate(180deg) contrast(.9) !important; background-color: #fff !important }
        img, video, canvas, iframe, embed, object, svg image, [style*="background-image"]
            { filter: invert(1) hue-rotate(180deg) !important }
        """

    /// Whether most of what shows is light. The page has a moment to take its dark colours.
    fileprivate static let isLight = """
        await new Promise(done => setTimeout(done, 200));
        const paint = document.createElement('canvas').getContext('2d', {willReadFrequently: true});
        const lit = colour => {
            paint.clearRect(0, 0, 1, 1);
            paint.fillStyle = colour;
            paint.fillRect(0, 0, 1, 1);
            const [r, g, b, a] = paint.getImageData(0, 0, 1, 1).data;
            return a < 128 ? null : r * .3 + g * .59 + b * .11 > 128;
        };
        const bare = !(getComputedStyle(document.documentElement).colorScheme.includes('dark')
            && matchMedia('(prefers-color-scheme: dark)').matches);
        const seen = [[.5, .1], [.1, .5], [.5, .5], [.9, .5], [.5, .9]].map(([x, y]) => {
            for (let at = document.elementFromPoint(innerWidth * x, innerHeight * y); at; at = at.parentElement) {
                const is = lit(getComputedStyle(at).backgroundColor);
                if (is !== null) return is;
            }
            return bare;
        });
        return seen.filter(Boolean).length > 2;
        """

    static let handler = "kelpLook"
    /// Frames the part under the pointer and tells Kelp of the one clicked, until Esc. The page gets none of it.
    fileprivate static func picker(accent: NSColor) -> String {
        """
        (() => {
            globalThis.kelpPick?.();
            const over = document.createElement('div'), frame = document.createElement('div');
            over.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483647;cursor:crosshair';
            frame.style.cssText = 'all:initial;position:fixed;display:none;pointer-events:none;box-sizing:border-box;'
                + 'border:2px solid \(accent.hexString);background:\(accent.hexString)33;border-radius:4px';
            over.append(frame);
            document.documentElement.append(over);
            const size = part => { const r = part.getBoundingClientRect(); return r.width * r.height; };
            let part = null;
            const find = e => {
                over.style.pointerEvents = 'none';
                part = document.elementFromPoint(e.clientX, e.clientY);
                over.style.pointerEvents = 'auto';
                if (!part || part === document.documentElement || part === document.body) part = null;
                // The box around it that is hardly larger goes too, or an empty one stays.
                while (part?.parentElement && part.parentElement !== document.body
                    && part.parentElement !== document.documentElement
                    && size(part.parentElement) <= size(part) * 1.2) part = part.parentElement;
                const r = part?.getBoundingClientRect();
                frame.style.display = r ? 'block' : 'none';
                if (r) Object.assign(frame.style,
                    {left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'});
            };
            const only = rule => document.querySelectorAll(rule).length === 1;
            const lasts = name => !/\\d{3}|[a-z]\\d+[a-z]|\\d[a-z]+\\d/i.test(name);   // not one made up at each build
            const named = at => {
                const tag = CSS.escape(at.localName);
                const rules = [at.id && lasts(at.id) ? '#' + CSS.escape(at.id) : '',
                    tag + [...at.classList].filter(lasts).map(name => '.' + CSS.escape(name)).join(''),
                    ...['aria-label', 'data-testid', 'role'].filter(name => at.hasAttribute(name))
                        .map(name => `${tag}[${name}=${CSS.escape(at.getAttribute(name))}]`)];
                return rules.find(rule => rule && rule !== tag && only(rule));
            };
            const place = at => {
                const same = [...at.parentElement.children].filter(one => one.localName === at.localName);
                return CSS.escape(at.localName) + (same.length > 1 ? `:nth-of-type(${same.indexOf(at) + 1})` : '');
            };
            const rule = part => {
                const own = named(part);
                if (own) return {selector: own};
                let path = place(part);
                for (let at = part.parentElement; at && at !== document.body; at = at.parentElement) {
                    const near = named(at);
                    if (near) return {selector: near + ' > ' + path, page: location.pathname};
                    path = place(at) + ' > ' + path;
                }
                return {selector: 'body > ' + path, page: location.pathname};
            };
            const pick = e => {
                e.preventDefault();
                e.stopPropagation();
                find(e);
                if (part) webkit.messageHandlers.\(handler).postMessage(rule(part));
                frame.style.display = 'none';
            };
            const key = e => {
                if (e.key !== 'Escape') return;
                e.preventDefault();
                e.stopImmediatePropagation();
                globalThis.kelpPick();
            };
            over.addEventListener('mousemove', find);
            over.addEventListener('click', pick);
            addEventListener('keydown', key, true);
            globalThis.kelpPick = () => {
                over.remove();
                removeEventListener('keydown', key, true);
                globalThis.kelpPick = null;
            };
        })()
        """
    }
}

extension BrowserTab {
    /// Not on an agent's page, which it reads as it comes, nor on a private one, whose site isn't to be kept.
    private var wears: Bool { home != nil && !agent && !isPrivate }

    func followLook() {
        guard wears else { return }
        let content = web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: Self.world, name: SiteLooks.handler)
        let looks = SiteLooks.of(app)
        track(owner: self) {
            looks.script
        } changed: { [weak self, weak content] script in
            guard let self, let content else { return }
            // Added again after a change, it takes the earlier one's place on the next page.
            content.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
            guard web.url != nil else { return }   // an empty tab has nothing to dress, nor a process yet
            web.evaluateJavaScript(script, in: nil, in: Self.world)
            wearLook()
        }
    }

    /// A site with dark colours of its own shows them; one that is turned over is light before it is.
    func wearLook() {
        guard wears, conditions.appearance == nil else { return }
        let dark = ownHost.flatMap { SiteLooks.of(app).kept[$0]?.dark }
        let look = dark.flatMap { NSAppearance(named: $0 == .own ? .darkAqua : .aqua) }
        if web.appearance != look { web.appearance = look }
    }

    func addLook(to menu: NSMenu) {
        guard wears, let site = ownHost else { return }
        let looks = SiteLooks.of(app), look = looks.kept[site]
        menu.add(String(localized: "Always Dark")) { [weak self] in Task { await self?.toggleDark(site) } }
            .state = look?.dark == nil ? .off : .on
        let fonts = NSMenu()
        for font in [nil] + SiteLook.Font.allCases {
            fonts.add(font?.name ?? String(localized: "The Site’s Own")) {
                looks.kept[site, default: SiteLook()].font = font
            }.state = look?.font == font ? .on : .off
        }
        menu.add(String(localized: "Font"), submenu: fonts)
        menu.add(String(localized: "Hide Parts of This Site…")) { [weak self] in self?.pickParts() }
        if look?.hidden.isEmpty == false {
            menu.add(String(localized: "Show Hidden Parts")) { looks.kept[site]?.hidden = [] }
        }
    }

    func toggleDark(_ site: String) async {
        let looks = SiteLooks.of(app)
        if looks.kept[site]?.dark != nil {
            looks.kept[site]?.dark = nil
            return
        }
        reader.close()   // the page itself is looked at
        web.appearance = NSAppearance(named: .darkAqua)
        do {
            let light = try await web.callAsyncJavaScript(SiteLooks.isLight, contentWorld: Self.world) as? Bool
            guard ownHost == site else { return wearLook() }   // gone on meanwhile
            looks.kept[site, default: SiteLook()].dark = light == true ? .turned : .own
        } catch {
            wearLook()
            Banner.show(
                String(localized: "Couldn’t make the page dark: \(error.localizedDescription)"), style: .error)
        }
    }

    func pickParts() {
        reader.close()
        web.window?.makeFirstResponder(web)   // Esc is the page's to hear
        web.evaluateJavaScript(SiteLooks.picker(accent: .themeAccent), in: nil, in: Self.world)
        SiteLooks.of(app).tell(String(localized: "Click what you don’t want to see. Press Esc when you’re done."))
    }

    /// The part the user clicked. Only Kelp's own script can say it.
    func hide(_ said: Any) {
        guard let site = ownHost, let said = said as? [String: String], let selector = said["selector"] else { return }
        let part = SiteLook.Part(selector: selector, page: said["page"]), looks = SiteLooks.of(app)
        looks.kept[site, default: SiteLook()].hidden.append(part)
        let undo = (
            title: String(localized: "Undo"),
            run: { @MainActor in
                looks.kept[site]?.hidden.removeAll { $0 == part }
                return
            }
        )
        looks.tell(
            part.page == nil
                ? String(localized: "Hidden on \(BrowserHistory.bare(site))")
                : String(localized: "Hidden on this page"),
            action: undo)
    }
}
