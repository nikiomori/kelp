// The page's side of its translation: finds its sentences, tells those near the screen, and puts others in their place.
extension PageTranslation {
    static let script = #"""
        if (globalThis.kelpWords) return;
        const skip = 'script,style,noscript,template,textarea,input,select,code,pre,kbd,samp,svg,math,[translate="no"],'
            + '.notranslate,[contenteditable=""],[contenteditable="true"]';
        const letter = /\p{L}/u, word = /\p{L}{2}|^\s*\p{L}/u;   // "4.1k" is no word
        const shown = new Map(), known = new Map();
        let units = new Map(), sent = new Map(), next = 0, on = false, into = '', roots = new Set(), soon = 0;
        let moved = [], made = [];   // the links that changed places, and the texts that had none

        // What stands in a line of its own: a sentence never goes on past it.
        const blockOf = (node, seen) => {
            let at = node.parentElement;
            const path = [];
            while (at && !seen.has(at)) {
                path.push(at);
                const way = getComputedStyle(at).display;
                if (way !== 'inline' && way !== 'contents') { seen.set(at, at); break; }
                at = at.parentElement;
            }
            const block = at ? seen.get(at) : document.body;
            for (const one of path) seen.set(one, block);
            return block;
        };
        // Code and names stand in their sentence as they are, or it would have a hole where they were.
        const stays = 'code,kbd,samp,[translate="no"],.notranslate';
        const said = node => node.nodeType === 3 ? node.nodeValue : node.textContent;
        const collect = root => {
            if (!root.isConnected || (root.nodeType === 1 ? root : root.parentElement)?.closest(skip)) return;
            const seen = new Map();
            let unit = null;
            const end = () => {
                const says = unit?.nodes.some(node => node.nodeType === 3 && letter.test(node.nodeValue));
                if (says) units.set(++next, unit);
                unit = null;
            };
            const take = node => {
                const now = shown.get(node);
                if (now && now.to === node.nodeValue) return end();
                const block = blockOf(node, seen);
                if (unit && unit.block !== block) end();
                if (!unit && !said(node).trim()) return;
                unit ??= { block, nodes: [] };
                unit.nodes.push(node);
            };
            const hold = node => {
                if (!node.matches(stays) || !node.textContent.trim()) return;
                if (getComputedStyle(node).display.startsWith('inline')) take(node); else end();
            };
            if (root.nodeType === 3) { take(root); return end(); }
            const walk = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, node => {
                if (node.nodeType !== 1 || !node.matches(skip)) return NodeFilter.FILTER_ACCEPT;
                hold(node);
                return NodeFilter.FILTER_REJECT;
            });
            for (let node = walk.nextNode(); node; node = walk.nextNode()) {
                if (node.nodeType === 3) take(node);
                else if (node.localName === 'br' || node.localName === 'hr') end();
            }
            end();
        };
        // A unit's parts. Its words lie in `main`, the element all of it is in; what else is in there holds words of
        // its own (a link, bold, code), which stay in it.
        const shape = unit => {
            const own = node => node.parentNode === unit.main && node.nodeType === 3;
            const all = unit.nodes.reduce((sum, node) => sum + said(node).trim().length, 0);
            unit.main = unit.nodes[0].parentNode;
            while (!unit.nodes.every(node => unit.main.contains(node))) unit.main = unit.main.parentNode;
            // One around nearly all of it, as a style has: its words are the text, not a link in it.
            while (!unit.nodes.some(node => own(node) && letter.test(node.nodeValue))) {
                const most = [...unit.main.children].find(one => unit.nodes.reduce(
                    (sum, node) => sum + (one.contains(node) ? said(node).trim().length : 0), 0) > all * 0.7);
                if (!most || unit.nodes.includes(most)) break;
                unit.main = most;
            }
            const parts = [], inside = new Map();
            for (const node of unit.nodes) {
                let holder = node;
                while (!holder.parentNode.contains(unit.main)) holder = holder.parentNode;
                const held = !own(node) && said(node).trim() !== '';
                const fixed = node.nodeType !== 3 || held && !word.test(node.nodeValue);
                const way = held && node.parentElement.closest('a[href]')?.href.split(/[\/=]/).at(-1);
                const named = !!way && way === said(node).trim().replace(/^@/, '');
                const part = { node, holder: held ? holder : null, held, fixed, named, from: said(node) };
                if (held) inside.set(holder, [...inside.get(holder) ?? [], part]);
                parts.push(part);
            }
            // A footnote's [3] is one thing, whatever it's made of.
            for (const [holder, own] of inside) {
                if (holder.nodeType !== 1 || own.some(part => word.test(part.from))) continue;
                const from = said(holder);
                const one = { node: holder, holder, held: true, fixed: true, from };
                parts.splice(parts.indexOf(own[0]), own.length, one);
            }
            unit.parts = parts;
        };
        const write = (node, to) => {
            shown.set(node, { from: node.nodeValue, to });
            node.nodeValue = to;
        };
        // Puts the elements where the others of them are. The rest of the page stays as it is.
        const swap = (places, order) => {
            const marks = places.map(one => {
                const mark = document.createComment('');
                one.before(mark);
                return mark;
            });
            marks.forEach((mark, index) => mark.replaceWith(order[index]));
        };
        // `told` has the parts in the translation's order, each a place in the unit's (none for words between links)
        // and its text.
        const put = (unit, told) => {
            const { parts, main } = unit;
            if (parts.some(part => !part.node.isConnected || said(part.node) !== part.from)) {
                roots.add(unit.block);   // the page changed it meanwhile
                return later();
            }
            const places = [...new Set(parts.filter(part => part.held).map(part => part.holder))];
            const order = [], gaps = [''], texts = new Map();
            let last = null;
            for (const [index, text] of told) {
                const part = parts[index];
                if (!part?.held) { gaps[gaps.length - 1] += text; continue; }
                if (order.at(-1) === part.holder) {   // words between two parts of one link are the link's
                    if (!last.fixed) texts.set(last, texts.get(last) + gaps.at(-1));
                    gaps[gaps.length - 1] = '';
                } else if (!order.includes(part.holder)) { order.push(part.holder); gaps.push(''); }
                texts.set(part, (texts.get(part) ?? '') + text);
                last = part;
            }
            if (order.length !== places.length) return;
            for (const [part, text] of texts) if (!part.fixed) write(part.node, text);
            if (order.some((one, index) => one !== places[index]) && places.every(one => one.parentNode === main)) {
                swap(places, order);
                moved.push({ main, places, order });
            } else { order.splice(0, order.length, ...places); }
            // The words before, between and after the links go into the text that is there.
            const there = gaps.map(() => []);
            let gap = 0;
            for (const part of parts) {
                if (part.held) gap = places.indexOf(part.holder) + 1;
                else if (part.node.parentNode === main) there[gap].push(part);
                else if (gaps[gap]) write(part.node, '');   // a space of its own: the words bring theirs
            }
            gaps.forEach((text, index) => {
                const [first, ...rest] = there[index];
                rest.forEach(part => write(part.node, ''));
                if (first) {
                    const space = index > 0 && index < gaps.length - 1 && !first.from.trim();
                    return write(first.node, text || (space ? ' ' : ''));
                }
                if (!text) return;
                const node = document.createTextNode(text);
                shown.set(node, { from: '', to: text });
                made.push(node);
                if (index) order[index - 1].after(node); else order[0].before(node);
            });
        };
        // Tells the units from a screen above to a screen below.
        const tell = () => {
            soon = 0;
            if (!on) return;
            for (const root of roots) collect(root);
            roots.clear();
            const list = [];
            for (const [id, unit] of units) {
                if (!unit.nodes[0].isConnected) { units.delete(id); continue; }
                const parent = unit.nodes[0].parentElement, box = parent.getBoundingClientRect();
                const seen = parent.checkVisibility({ visibilityProperty: true, opacityProperty: true });
                if (!box.width || !seen || box.top > innerHeight * 2 || box.bottom < -innerHeight) continue;
                units.delete(id);
                shape(unit);
                const parts = unit.parts.map(({ from, held, fixed, named }) =>
                    ({ text: from.replace(/\s+/g, ' '), held, fixed, named: !!named }));
                unit.key = JSON.stringify(parts);
                if (known.has(unit.key)) { put(unit, known.get(unit.key)); continue; }
                sent.set(id, unit);
                const here = box.bottom > 0 && box.top < innerHeight;
                const long = parts.map(one => one.text).join('').length > 40;
                list.push({ id, parts, order: (here ? 0 : 2) + (long ? 0 : 1) });
            }
            // What is being read comes first: the text on the screen, then its buttons, then what is around it.
            list.sort((a, b) => a.order - b.order);
            if (list.length) webkit.messageHandlers.kelpWords.postMessage(list);
        };
        const later = () => { if (on && !soon) soon = setTimeout(tell, 200); };
        const watch = new MutationObserver(changes => {
            for (const change of changes) {
                if (change.type === 'childList') change.addedNodes.forEach(node => roots.add(node));
                else if (shown.get(change.target)?.to !== change.target.nodeValue) roots.add(change.target);
            }
            if (roots.size) later();
        });
        addEventListener('scroll', later, { capture: true, passive: true });
        addEventListener('resize', later);
        addEventListener('pagehide', () => kelpWords.stop());   // Back would show it translated, as its own words
        const page = () => globalThis.kelpRead?.box ?? document.body;   // the article, in the reading view
        globalThis.kelpWords = {
            get into() { return on ? into : null; },
            start(language) {
                if (on) return;
                if (into !== language) known.clear();
                (into = language, on = true);
                roots.add(page());
                tell();
                watch.observe(page(), { childList: true, subtree: true, characterData: true });
            },
            put(id, parts) {
                const unit = sent.get(id);
                sent.delete(id);
                if (!on || !unit) return;
                known.set(unit.key, parts);
                put(unit, parts);
            },
            stop() {
                on = false;
                watch.disconnect();
                for (const node of made) node.remove();
                for (const { main, places, order } of moved.reverse())
                    if (order.every(one => one.parentNode === main)) swap(order, places);
                (moved = [], made = []);
                for (const [node, was] of shown) if (node.nodeValue === was.to) node.nodeValue = was.from;
                for (const all of [shown, units, sent, roots]) all.clear();
            }
        };
        """#
}
