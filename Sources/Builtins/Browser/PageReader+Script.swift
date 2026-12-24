// The page's side of its reading view: finds the article, and shows a clean copy of it in the page's place.
extension PageReader {
    /// Limit: finds an article by where most of the page's prose is, not by rules for single sites, and leaves out
    /// drawings that are in the page itself (svg).
    static let script = #"""
        if (globalThis.kelpRead) return;
        const away = 'script,style,noscript,template,nav,aside,footer,button,input,select,textarea,label,dialog,canvas,'
            + 'svg,[hidden],[role="navigation"],[role="complementary"],[role="search"],[role="dialog"]';
        const junk = new RegExp('comment|sidebar|related|recommend|share|sharing|social|promo|advert|sponsor|newsletter'
            + '|subscri|cookie|breadcrumb|paginat|no-?print|sr-only|visually-hidden|screen-reader|editsection', 'i');
        const media = 'iframe[src*="youtube.com/embed"],iframe[src*="youtube-nocookie.com/embed"],'
            + 'iframe[src*="player.vimeo.com/video"]';
        const skipped = el => {
            if (el.matches(away)) return true;
            if (el.ariaHidden === 'true' && el.textContent.length < 30) return true;
            // A name like "has-sidebar" is also given to what the article is in.
            return junk.test(el.id + ' ' + (el.getAttribute('class') ?? ''))
                && !el.matches('html,body,main,article') && !el.querySelector('main,article,h1');
        };
        const blocks = 'p,li,dd,td,blockquote,pre,div,section,article,main,body';
        // A letter of Chinese or Japanese says about as much as three of another script.
        const dense = /[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]/g;
        const size = text => text.trim().length + 2 * (text.match(dense)?.length ?? 0);

        /// What most of the page's prose is in, or null on a page that is no article.
        const find = () => {
            if (!document.body) return null;
            const lengths = new Map(), sums = new Map();
            const all = NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT;
            const walk = document.createTreeWalker(document.body, all, node =>
                node.nodeType === 1 && (node.localName === 'a' || skipped(node))
                    ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT);
            for (let node = walk.nextNode(); node; node = walk.nextNode()) {
                if (node.nodeType !== 3 || !node.nodeValue.trim()) continue;
                const block = node.parentElement.closest(blocks);
                lengths.set(block, (lengths.get(block) ?? 0) + size(node.nodeValue));
            }
            const prose = [...lengths].filter(([block, length]) => length >= 80 && block.checkVisibility());
            const total = prose.reduce((sum, [, length]) => sum + length, 0);
            if (total < (prose.length < 2 ? 1500 : 600)) return null;   // one block: its lines are only broken
            for (const [block, length] of prose)
                for (let at = block; at; at = at.parentElement) sums.set(at, (sums.get(at) ?? 0) + length);
            let at = document.body;
            for (let next = at; next;) {
                at = next;
                next = [...at.children].find(child => (sums.get(child) ?? 0) >= total * .6);
            }
            if (at.matches('p,li,blockquote,pre')) at = at.parentElement;   // one long paragraph isn't all of it
            at = at.closest('article') ?? at;   // with its heading and what stands under it
            // Prose right before it is its opening, or the question it answers. Straight in the page it is a notice.
            for (let part = at, up; (up = part.parentElement) && up !== document.body; part = up)
                for (let one = part.previousElementSibling; one; one = one.previousElementSibling)
                    if (sums.has(one)) { at = up; break; }
            // A list of articles: a front page, results of a search, a feed.
            const linked = at.querySelectorAll(':is(h2,h3,h4) a[href]:not([href^="#"]), a[href] :is(h2,h3,h4)').length;
            const several = [...at.querySelectorAll('article')].filter(one => sums.has(one)).length > 2;
            const links = [...at.querySelectorAll('a[href]:not([href^="#"])')]
                .reduce((sum, a) => sum + size(a.textContent), 0);
            return several || linked > 3 && linked * 2 > prose.length || links > sums.get(at) * .7 ? null : at;
        };

        const kept = new Set(('p h2 h3 h4 h5 h6 ul ol li blockquote pre code em strong b i a figure figcaption '
            + 'table thead tbody tfoot tr td th caption br hr sub sup dl dt dd mark del ins s u small q cite '
            + 'abbr time kbd samp var ' + 'ruby rt rp details summary').split(' '));
        const own = new Set(('p h2 h3 h4 h5 h6 ul ol blockquote pre figure table hr dl details div img video '
            + 'iframe').split(' '));
        const make = (name, fields = {}) => Object.assign(document.createElement(name), fields);
        const full = el => el.textContent.trim() || el.querySelector?.('img,video,iframe,math,hr,br');
        const web = address => /^(https?|mailto|tel):/.test(address);

        const picture = el => {
            const late = el.dataset.src ?? el.dataset.original ?? el.dataset.lazySrc;
            let src = el.currentSrc || el.src;
            if (late && (!src || src.startsWith('data:'))) src = new URL(late, document.baseURI).href;
            if (!src || el.naturalWidth > 1 && el.naturalWidth < 80) return null;   // an icon
            return make('img', { src, alt: el.alt });
        };
        const video = el => {
            const src = el.currentSrc || el.src || el.querySelector('source')?.src;
            if (!src || src.startsWith('blob:')) return null;
            return make('video', { src, poster: el.poster, controls: true, preload: 'metadata' });
        };
        /// A copy made only of what is known here: nothing of the page's looks or scripts comes along.
        const copy = node => {
            if (node.nodeType === 3) return document.createTextNode(node.nodeValue);
            if (node.nodeType !== 1) return null;
            if (node.matches(media)) return make('iframe', { src: node.src, allow: 'fullscreen; encrypted-media' });
            if (node.namespaceURI.endsWith('MathML')) {
                if (node.localName.startsWith('annotation')) return null;
                const math = document.createElementNS(node.namespaceURI, node.localName);
                math.append(...[...node.childNodes].map(copy).filter(Boolean));
                return math;
            }
            if (node.matches('.katex, mjx-container')) {   // its drawing and its words are the same
                const math = node.querySelector('math');
                return math && copy(math);
            }
            if (skipped(node) || !node.checkVisibility() && node.localName !== 'details'
                && !node.closest('details')) return null;
            if (node.localName === 'img') return picture(node);
            if (node.localName === 'video') return video(node);
            if (node.localName === 'h1') return null;   // it stands at the top
            if (!kept.has(node.localName)) return flow(node);
            const to = make(node.localName);
            if (node.id) to.id = node.id;
            if (node.localName === 'pre') { to.textContent = node.innerText; return to; }
            if (node.localName === 'a' && web(node.href)) to.href = node.href;
            if (node.localName === 'ol' && node.start !== 1) to.start = node.start;
            for (const name of ['colSpan', 'rowSpan']) if (node[name] > 1) to[name] = node[name];
            to.append(...[...node.childNodes].map(copy).filter(Boolean));
            if (/^h\d$/.test(to.localName)) for (const a of to.querySelectorAll('a')) {   // a heading's link to itself
                if (a.textContent.trim().length < 2) a.remove();
                else if (a.hash && a.pathname === location.pathname) a.replaceWith(...a.childNodes);
            }
            return /^([bh]r|t[dh])$/.test(to.localName) || full(to) ? to : null;
        };
        /// What is in an element that itself isn't kept. In a line of its own, its words are a paragraph.
        const flow = el => {
            const all = document.createDocumentFragment();
            const lined = /^(inline|contents)/.test(getComputedStyle(el).display);
            let line = null;
            for (const child of [...el.childNodes].map(copy).filter(Boolean)) {
                for (const part of child.nodeType === 11 ? [...child.childNodes] : [child]) {
                    if (lined || own.has(part.localName)) { line = null; all.append(part); continue; }
                    if (!line) all.append(line = make('p'));
                    line.append(part);
                }
            }
            for (const p of all.querySelectorAll(':scope > p')) if (!full(p)) p.remove();
            return all;
        };

        const meta = name => document.querySelector(`meta[name="${name}"], meta[property="${name}"]`)?.content?.trim();
        const looks = font => `
            :host { all: initial !important; display: block !important;
                --text: #1d1d1f; --soft: #6e6e73; --line: #d9d9de; --back: #fff; --tint: #f4f4f6;
                background: var(--back) !important; min-height: 100vh; }
            :host(.dark) { --text: #dedee3; --soft: #98989f; --line: #3c3c41; --back: #1b1b1d; --tint: #28282b;
                color-scheme: dark; }
            main { box-sizing: border-box; max-width: 728px; margin: 0 auto; padding: 56px 24px 120px;
                color: var(--text); font: 19px/1.62 ${font}, serif; overflow-wrap: break-word; }
            header { margin-bottom: 32px; }
            header div { font: 13px/1.4 system-ui; color: var(--soft); }
            h1 { font-size: 36px; line-height: 1.16; margin: 8px 0 12px; text-wrap: balance; }
            h2 { font-size: 26px; } h3 { font-size: 21px; } h4, h5, h6 { font-size: 19px; }
            h2, h3, h4, h5, h6 { line-height: 1.3; margin: 1.7em 0 .5em; }
            p, ul, ol, dl, pre, table, figure, blockquote, details { margin: 0 0 1.1em; }
            li { margin: .3em 0; } li > p { margin: 0; }
            a { color: inherit; text-decoration-color: var(--soft); text-underline-offset: 3px; }
            a:hover { text-decoration-color: currentColor; }
            img, video, iframe { display: block; max-width: 100%; height: auto; margin: 0 auto 1.1em;
                border-radius: 6px; }
            p img, td img { display: inline-block; margin: 0; }
            iframe { width: 100%; aspect-ratio: 16 / 9; border: 0; }
            figure img, figure video { margin-bottom: 8px; }
            figcaption, small, caption { font: 14px/1.45 system-ui; color: var(--soft); }
            blockquote { padding-left: 20px; border-left: 3px solid var(--line); margin-inline: 0; }
            code, kbd, samp, pre { font: 15px/1.55 ui-monospace; }
            :not(pre) > code { background: var(--tint); border-radius: 4px; padding: 1px 4px; }
            pre { background: var(--tint); border-radius: 8px; padding: 14px 16px; overflow-x: auto; }
            table { display: block; overflow-x: auto; border-collapse: collapse; font: 15px/1.5 system-ui; }
            td, th { border-bottom: 1px solid var(--line); padding: 7px 12px 7px 0; text-align: start;
                vertical-align: top; }
            hr { border: 0; border-top: 1px solid var(--line); margin: 2em 0; }
            mark { background: #ffe58a; color: #1d1d1f; }
            @media print { main { max-width: none; padding: 0; } }`;
        const place = new CSSStyleSheet();
        place.replaceSync('html:root { display: block !important; height: auto !important; '
            + 'overflow: visible !important; filter: none !important; padding: 0 !important;'
            + 'margin: 0 !important; position: static !important }'
            + 'html:root > body { display: none !important }');

        const read = {
            box: null,
            /// Whether there is an article. One that a script draws comes a little after the page.
            async waits() {
                for (const wait of [0, 1000, 3000]) {
                    await new Promise(done => setTimeout(done, wait));
                    if (read.box || find()) return true;
                }
                return false;
            },
            open(font, dark) {
                if (read.box) return true;
                const words = globalThis.kelpWords, into = words?.into;
                words?.stop();   // the copy is of the page's own words, and is translated itself
                const from = find();
                const text = from && flow(from);
                if (!text?.textContent.trim()) { if (into) words.start(into); return false; }

                const heading = from.querySelector('h1') ?? [...document.querySelectorAll('h1')].find(one =>
                    one.checkVisibility() && document.title.includes(one.textContent.trim()));
                const title = heading?.textContent.trim() || meta('og:title') || document.title;
                const by = meta('author'), top = make('header');
                const line = textContent => top.append(make('div', { textContent }));
                line(location.host.replace(/^www\./, ''));
                top.append(make('h1', { textContent: title }));
                if (by && !web(by) && !text.textContent.slice(0, 600).includes(by)) line(by);
                read.box = make('main', { dir: getComputedStyle(from).direction,
                    lang: from.closest('[lang]')?.lang || document.documentElement.lang });
                read.box.append(top, text);

                const host = make('div'), sheet = new CSSStyleSheet();
                sheet.replaceSync(looks(font));
                host.className = dark || matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : '';
                const shade = host.attachShadow({ mode: 'closed' });
                shade.adoptedStyleSheets = [sheet];
                shade.append(read.box);
                // A note's number and the way back lead to places on the page that isn't there.
                shade.addEventListener('click', e => {
                    const to = e.target.closest?.('a[href]');
                    if (!to?.hash || to.href.split('#')[0] !== location.href.split('#')[0]) return;
                    const target = shade.getElementById(decodeURIComponent(to.hash.slice(1)));
                    e.preventDefault();
                    target?.scrollIntoView({ block: 'center' });
                });
                const was = [scrollX, scrollY];
                document.adoptedStyleSheets = [...document.adoptedStyleSheets, place];
                document.documentElement.append(host);
                scrollTo({ top: 0, left: 0, behavior: 'instant' });
                const key = e => {
                    e.stopImmediatePropagation();   // they are for a page that isn't seen
                    if (e.key !== 'Escape' || e.type !== 'keydown' || document.fullscreenElement) return;
                    read.close();
                    webkit.messageHandlers.kelpRead.postMessage(0);
                };
                for (const type of ['keydown', 'keyup', 'keypress']) addEventListener(type, key, true);
                addEventListener('pagehide', read.close);   // Back would show it as it was left
                read.shut = () => {
                    for (const type of ['keydown', 'keyup', 'keypress']) removeEventListener(type, key, true);
                    removeEventListener('pagehide', read.close);
                    host.remove();
                    document.adoptedStyleSheets = [...document.adoptedStyleSheets].filter(one => one !== place);
                    scrollTo({ left: was[0], top: was[1], behavior: 'instant' });
                };
                if (into) words.start(into);
                return true;
            },
            close() {
                if (!read.box) return;
                const words = globalThis.kelpWords, into = words?.into;
                words?.stop();
                read.box = null;
                read.shut();
                if (into) words.start(into);
            }
        };
        globalThis.kelpRead = read;
        """#
}
