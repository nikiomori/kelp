import AppKit
import Core
import DesignKit
import EditorKit

/// The page editor's own bar in Kelp's look. Of what the editor puts there only its comment button and that button's
/// menu stay, because an ordinary page has no other way to comment; Kelp's words and buttons stand around them. It runs
/// in a world of its own beside the editor's page, whose code can't call it. The page's code could still find Kelp's
/// buttons in the bar, so they answer only a press of the user's.
///
/// Limit: it knows the bar by its markup, so it is looked at again for each new version of the editor
/// (`PageEditorTool.package`).
enum ClaudePageScript {
    static let handler = "kelpPage"
    /// Runs in every frame of the page: says when one has loaded. And a comment is for the chat, so the editor's "Send
    /// to" box under a new comment or a reply starts ticked, where the editor would only keep the comment on the page.
    /// Once the user has unticked it, or removed the agent's name with Backspace, it stays as they left it. And the dot
    /// for a page that was just changed doesn't blink. A canvas doesn't say that a comment was sent, which the editor
    /// says once Kelp has it: there it waits for the user (in the languages the editor has).
    static let frames = """
        (() => {
          addEventListener('load', () => webkit.messageHandlers.kelpPage.postMessage('frame'));
          const still = new CSSStyleSheet(); still.replaceSync('.animate-pulse { animation: none !important }');
          document.adoptedStyleSheets.push(still);
          const theirs = new WeakSet(); let ours = false;
          const at = e => e.composedPath()[0];   // the editor's comments are in a shadow root
          const box = e => at(e).closest?.('[data-cds=CommentComposer]')?.querySelector('[data-cds=Checkbox]');
          const on = (type, run) => addEventListener(type, e => { const b = box(e); if (b) run(b, e); }, true);
          const tick = b => {
            if (theirs.has(b) || !b.matches('[data-unchecked]')) return;
            ours = true; b.click(); ours = false;
          };
          on('focusin', tick); on('input', tick);
          on('click', (b, e) => { if (!ours && b.contains(at(e))) theirs.add(b); });
          on('keydown', (b, e) => {
            if (e.key === 'Backspace' && at(e).selectionEnd === 0 && b.matches('[data-checked]')) theirs.add(b);
          });
          if (!location.hostname.startsWith('design.')) return;
          const sent = /^(Sent to|Enviado|已发送给|已發送至)|(に送信済み|전송됨)$/;
          new MutationObserver(() => {
            for (const note of document.querySelectorAll('[data-toast]:not([data-kelp-seen])')) {
              note.toggleAttribute('data-kelp-seen', true);
              const said = note.querySelector('[data-toast-body]')?.firstElementChild?.textContent ?? '';
              if (sent.test(said)) note.style.display = 'none';
            }
          }).observe(document, { childList: true, subtree: true });
        })();
        """
    static let source = """
        (() => {
          const post = what => webkit.messageHandlers.kelpPage.postMessage(what);
          const el = (tag, name) => Object.assign(document.createElement(tag), { className: name });
          const css = el('style', ''), left = el('div', 'kelp-left');
          const changes = el('div', 'kelp-right'), right = el('div', 'kelp-right');
          const kind = el('b', ''), place = el('i', ''); left.append(kind, place);
          const button = (what, main) => {
            const b = el('button', main ? 'kelp-main' : 'kelp-plate');
            b.type = 'button'; b.addEventListener('click', e => { if (e.isTrusted) post(what) }); return b;
          };
          const show = button('newer'), send = button('send', true), chat = button('chat'), more = button('more');
          more.className = 'kelp-more';
          let facts = null, told = false, late = false;
          const comments = /^(More comment|Comment|更多评论|评论)/;
          // The page's frame can't be used until the page is up; then the editor's cover over it fades for 150 ms.
          const up = () => document.querySelector('iframe[name="open-artifacts-shell"]')?.inert === false;
          // Words show whole or not at all: they wrap out of sight, once the agent has given its name's room up.
          const fit = () => {
            chat.classList.remove('kelp-logo');
            chat.classList.toggle('kelp-logo', !!chat.querySelector('img') && place.offsetTop > left.offsetTop);
          };
          const dress = () => {
            const bar = document.querySelector('header[aria-label]');
            if (!bar || !facts) return;
            const theirs = [...bar.children].filter(c => ![left, changes, right].includes(c)), tools = theirs.at(-1);
            for (const part of theirs.slice(0, -1)) part.toggleAttribute('data-kelp-off', true);
            for (const tool of tools?.children ?? []) {
              const all = [tool, ...tool.querySelectorAll('button')];
              tool.toggleAttribute('data-kelp-off', !all.some(b => comments.test(b.getAttribute('aria-label') ?? '')));
            }
            if (bar.firstChild !== left) bar.prepend(left);
            if (tools && tools.previousSibling !== changes) tools.before(changes);
            if (bar.lastChild !== right) bar.append(right);
            if (!css.isConnected) document.head.append(css);
            fit();
            if (!told && (up() || late)) { told = true; setTimeout(() => post('ready'), 200); }
          };
          changes.append(show, send); right.append(chat, more);
          window.kelpPageBar = next => {
            facts = next; css.textContent = next.css;
            kind.textContent = next.kind; place.textContent = next.newer || next.place;
            place.classList.toggle('kelp-newer', !!next.newer);
            show.hidden = !next.newer; show.textContent = next.show; show.title = next.newer;
            send.hidden = !next.send; send.textContent = next.send;
            chat.hidden = !next.agent; chat.title = next.agentTip; chat.replaceChildren(el('span', ''));
            chat.firstChild.textContent = next.agent; chat.setAttribute('aria-label', next.agent);
            if (next.icon) { const img = el('img', ''); img.src = next.icon; img.alt = ''; chat.prepend(img); }
            more.title = next.more; more.setAttribute('aria-label', next.more); more.innerHTML = next.dots;
            dress();
          };
          new MutationObserver(dress).observe(document.documentElement, {
            childList: true, subtree: true, attributes: true, attributeFilter: ['aria-label', 'inert'] });
          addEventListener('resize', fit);
          setTimeout(() => { late = true; dress(); }, 10000);   // a page that never says it is up is shown as it is
          post('here');
        })();
        """

    private static let dots = """
        <svg width="16" height="16" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3">\
        <circle cx="8" cy="8" r="6.6"/><g fill="currentColor" stroke="none"><circle cx="5" cy="8" r=".95"/>\
        <circle cx="8" cy="8" r=".95"/><circle cx="11" cy="8" r=".95"/></g></svg>
        """

    /// The call that shows `facts` in the bar, in the colours `view` has now and as tall as `height`.
    @MainActor static func show(_ facts: ClaudePageFacts, icon: NSImage?, in view: NSView, height: CGFloat) -> String {
        var style = ""
        view.effectiveAppearance.performAsCurrentDrawingAppearance { style = css(height: height) }
        let picture = icon?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
            .representation(using: .png, properties: [:])
        let words = [
            "css": style, "kind": facts.kind, "place": facts.place, "dots": dots,
            "newer": facts.newer ? String(localized: "Newer on claude.ai") : "", "show": String(localized: "Show It"),
            "send": facts.sendTitle ?? "", "agent": facts.hasChat ? facts.agent : "", "agentTip": facts.agentTip,
            "icon": picture.map { "data:image/png;base64," + $0.base64EncodedString() } ?? "",
            "more": String(localized: "More Actions")
        ]
        return "window.kelpPageBar?.(\(MarkdownTab.js(words)))"
    }

    /// The bar's look, from Kelp's own colours in the current appearance.
    @MainActor private static func css(height: CGFloat) -> String {
        let card = CodeEditor.page.background.hexString, size = NSFont.ui(TextSize.row).pointSize
        let button = TextSize.of(Metrics.iconButton), bar = "header[aria-label]"
        func rgba(_ color: NSColor) -> String {
            guard let c = color.usingColorSpace(.sRGB) else { return "transparent" }
            let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { String(Int(($0 * 255).rounded())) }
            return "rgba(\(parts.joined(separator: ",")),\(c.alphaComponent))"
        }
        return """
            :root,:root[data-theme]{--open-artifacts-surface:\(card)!important;
              --open-artifacts-canvas:\(card)!important}
            \(bar){height:\(height)px!important;padding:0 \(Metrics.inset)px!important;border:0!important;
              background:\(card)!important;gap:\(Metrics.gapWide)px!important;color:\(rgba(.labelColor))!important;
              font:400 \(size)px -apple-system,system-ui!important;white-space:nowrap}
            \(bar) [data-kelp-off],\(bar) [hidden]{display:none!important}
            \(bar) button{height:\(button)px!important;min-width:\(button)px;border:0;
              border-radius:\(Metrics.radiusSM)px!important;
              font:500 \(size)px -apple-system,system-ui!important;color:inherit}
            .kelp-left,.kelp-right{display:flex;align-items:center;gap:\(Metrics.gapWide)px;min-width:0}
            .kelp-left{flex:1;flex-wrap:wrap;height:\(button)px;overflow:hidden}
            .kelp-left::before{content:"";width:0;height:\(button)px;margin-right:-\(Metrics.gapWide)px}
            .kelp-left>*{line-height:\(button)px}
            .kelp-right{flex:none}.kelp-right:not(:has(>:not([hidden]))){display:none}
            .kelp-left b{font-weight:500}.kelp-left i{font-style:normal;
              color:\(rgba(.secondaryLabelColor))}.kelp-left i.kelp-newer{color:\(rgba(.systemOrange))}
            .kelp-plate,.kelp-main{display:inline-flex;align-items:center;gap:6px;padding:0 \(Metrics.gap)px}
            .kelp-plate{background:\(rgba(.fillRest))}.kelp-plate:hover,.kelp-more:hover{background:\(rgba(.fillHover))}
            \(bar) .kelp-main{background:\(rgba(.themeAccent));color:#fff}.kelp-main:hover{filter:brightness(1.08)}
            .kelp-plate img{width:\(Metrics.markMenu)px;height:\(Metrics.markMenu)px}.kelp-logo span{display:none}
            .kelp-more{display:inline-flex;align-items:center;justify-content:center;
              margin-right:-\((button - Metrics.markMenu) / 2)px;
              background:none;padding:0;color:\(rgba(.secondaryLabelColor))!important}
            """
    }
}
