// The page's side of its translation: finds its sentences, tells those near the screen, and puts others in their place.
extension PageTranslation {
    static let script = #"""
        if (globalThis.kelpWords) return;
        const skip = 'script,style,noscript,template,textarea,input,select,code,pre,kbd,samp,svg,math,[translate="no"],'
            + '.notranslate,[contenteditable=""],[contenteditable="true"]';
        const letter = /\p{L}/u, shown = new Map(), known = new Map();
        let units = new Map(), sent = new Map(), next = 0, on = false, into = '', roots = new Set(), soon = 0;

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
        const collect = root => {
            if (!root.isConnected || (root.nodeType === 1 ? root : root.parentElement)?.closest(skip)) return;
            const seen = new Map();
            let unit = null;
            const end = () => {
                if (unit && unit.nodes.some(node => letter.test(node.nodeValue))) units.set(++next, unit);
                unit = null;
            };
            const take = node => {
                const now = shown.get(node);
                if (now && now.to === node.nodeValue) return end();
                const block = blockOf(node, seen);
                if (unit && unit.block !== block) end();
                if (!unit && !node.nodeValue.trim()) return;
                unit ??= { block, nodes: [] };
                unit.nodes.push(node);
            };
            if (root.nodeType === 3) { take(root); return end(); }
            const walk = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, node =>
                node.nodeType === 1 && node.matches(skip) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT);
            for (let node = walk.nextNode(); node; node = walk.nextNode()) {
                if (node.nodeType === 3) take(node);
                else if (node.localName === 'br' || node.localName === 'hr') end();
            }
            end();
        };
        const put = (unit, parts) => {
            unit.nodes.forEach((node, index) => {
                if (node.nodeValue !== unit.from[index]) return;   // the page changed it meanwhile
                const from = node.nodeValue;
                let to = parts[index] ?? '';
                if (/^\s/.test(from) && !/^\s/.test(to)) to = ' ' + to;
                if (/\s$/.test(from) && !/\s$/.test(to)) to += ' ';
                shown.set(node, { from, to });
                node.nodeValue = to;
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
                unit.from = unit.nodes.map(node => node.nodeValue);
                const parts = unit.from.map(text => text.replace(/\s+/g, ' '));
                unit.key = JSON.stringify(parts);
                if (known.has(unit.key)) { put(unit, known.get(unit.key)); continue; }
                sent.set(id, unit);
                const here = box.bottom > 0 && box.top < innerHeight, long = parts.join('').length > 40;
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
                for (const [node, was] of shown) if (node.nodeValue === was.to) node.nodeValue = was.from;
                for (const all of [shown, units, sent, roots]) all.clear();
            }
        };
        """#
}
