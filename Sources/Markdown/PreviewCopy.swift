extension MarkdownHTML {
    /// JavaScript that copies a preview's selection as the document's own words and structure. WebKit's copy writes the
    /// page's look on every element, so text copied from a dark preview was pasted as light text on dark plates, with
    /// Kelp's line marks between the blocks. As plain text, lists keep their bullets, numbers and ticks, a table's cells
    /// stand a tab apart, and a formula is its TeX; words from inside one block are as selected. It runs like
    /// `scrollSync`. Text being typed over copies as in any field.
    public static let cleanCopy = """
        (function () {
          const kept = 'p, h1, h2, h3, h4, h5, h6, pre, ul, ol, table, blockquote, div, section, details, summary, hr';
          const inline = n => {
            if (n.nodeType === Node.TEXT_NODE) return n.data.replace(/[ \\t\\r\\n]+/g, ' ');
            if (n.nodeType !== Node.ELEMENT_NODE || n.matches('style, script')) return '';
            if (n.matches('br')) return '\\n';
            const tex = n.matches('.katex') && n.querySelector('annotation');
            return tex ? tex.textContent : [...n.childNodes].map(inline).join('');
          };
          const list = l => [...l.children].map(li => {
            const box = li.querySelector(':scope > input, :scope > p > input');
            const mark = (l.matches('ol') ? li.dataset.n + '. ' : '- ') + (box ? (box.checked ? '[x] ' : '[ ] ') : '');
            return mark + words(li, '\\n').replaceAll('\\n', '\\n' + ' '.repeat(l.matches('ol') ? mark.length : 2));
          }).join('\\n');
          const table = t => [...t.querySelectorAll('tr')]
            .map(r => [...r.children].map(c => words(c, ' ')).join('\\t')).join('\\n');
          function words(node, gap) {
            const parts = []; let run = '';
            const end = () => { run = run.replace(/ *\\n */g, '\\n').trim(); if (run) parts.push(run); run = ''; };
            for (const n of node.childNodes) {
              if (!n.matches?.(kept) && !n.querySelector?.(kept)) { run += inline(n); continue; }
              end();
              const text = n.matches('pre') ? n.textContent.replace(/\\n$/, '')
                : n.matches('ul, ol') ? list(n) : n.matches('table') ? table(n) : words(n, gap);
              if (text) parts.push(text);
            }
            end();
            return parts.join(gap);
          }
          addEventListener('copy', e => {
            const s = getSelection();
            if (!s.rangeCount || s.isCollapsed || e.target.closest?.('input, textarea, [contenteditable]')) return;
            const range = s.getRangeAt(0);
            let box = document.createElement('div');
            const items = [...document.querySelectorAll('ol > li')].filter(li => range.intersectsNode(li));
            for (const li of items) {   // an item's number, for a list copied from its middle
              li.dataset.n = (li.parentElement.start || 1) + [...li.parentElement.children].indexOf(li);
            }
            box.append(range.cloneContents());
            items.forEach(li => li.removeAttribute('data-n'));
            // Rows, items and lines of code keep the table, list or block they were cut from.
            let at = range.commonAncestorContainer;
            if (at.nodeType !== Node.ELEMENT_NODE) at = at.parentElement;
            for (; at?.matches('ul, ol, table, thead, tbody, tr, pre, pre *'); at = at.parentElement) {
              const part = at.cloneNode(false), outer = document.createElement('div');
              part.append(...box.childNodes); outer.append(part); box = outer;
            }
            const ours = '[data-line], .kelp-col, .kelp-markbtn, [data-task] ~ button';
            box.querySelectorAll(ours).forEach(m => m.remove());
            const plain = box.querySelector(kept) ? words(box, '\\n\\n') : s.toString();
            box.querySelectorAll('ol').forEach(l => { l.start = l.firstElementChild?.dataset.n ?? 1; });
            box.querySelectorAll('[data-n]').forEach(li => li.removeAttribute('data-n'));
            box.querySelectorAll('input[type=checkbox]').forEach(b => b.replaceWith(b.checked ? '☑' : '☐'));
            box.querySelectorAll('a[href]:not([href^="#"])').forEach(a => a.setAttribute('href', a.href));
            box.querySelectorAll('img[src]').forEach(i => i.setAttribute('src', i.src));
            e.clipboardData.setData('text/html', box.innerHTML);
            e.clipboardData.setData('text/plain', plain);
            e.preventDefault();
          });
        })();
        """

    /// JavaScript that turns the page's body from the rendered `old` into `new` (JavaScript string literals), touching
    /// only the blocks between the first and the last that differ: what is selected elsewhere stays selected, and drawn
    /// diagrams and formulas stay drawn. It gives false when the page has no body.
    public static func swap(from old: String, to new: String) -> String {
        """
        (() => {
          const body = document.querySelector('article.markdown-body');
          if (!body) return false;
          const nodes = html => {
            const t = document.createElement('template'); t.innerHTML = '\\n' + html + '\\n';   // as `page` writes it
            return [...t.content.childNodes];
          };
          const was = nodes(\(old)), now = nodes(\(new)), live = [...body.childNodes];
          const line = n => n.dataset?.line, same = (a, b) => line(a) && line(b) ? true : a.isEqualNode(b);
          const least = live.length === was.length ? Math.min(was.length, now.length) : 0;
          let head = 0, tail = 0;
          while (head < least && same(was[head], now[head])) head++;
          while (tail < least - head && same(was.at(-1 - tail), now.at(-1 - tail))) tail++;
          const number = (n, from) => { if (line(from)) n.dataset.line = line(from); };
          for (let i = 0; i < head; i++) number(live[i], now[i]);
          for (let i = 1; i <= tail; i++) number(live.at(-i), now.at(-i));
          const after = live[live.length - tail] ?? null;
          live.slice(head, live.length - tail).forEach(n => n.remove());
          for (const n of now.slice(head, now.length - tail)) body.insertBefore(n, after);
          return true;
        })()
        """
    }
}
