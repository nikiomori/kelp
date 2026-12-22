extension MarkdownHTML {
    /// JavaScript that copies a preview's selection as the document's own words and structure. WebKit's copy writes the
    /// page's look on every element, so text copied from a dark preview was pasted as light text on dark plates, with
    /// Kelp's line marks between the blocks. It runs like `scrollSync`. Text being typed over copies as in any field.
    public static let cleanCopy = """
        (function () {
          addEventListener('copy', e => {
            const s = getSelection();
            if (!s.rangeCount || s.isCollapsed || e.target.closest?.('input, textarea, [contenteditable]')) return;
            const range = s.getRangeAt(0);
            let box = document.createElement('div');
            box.append(range.cloneContents());
            // Rows, items and lines of code keep the table, list or block they were cut from.
            let at = range.commonAncestorContainer;
            if (at.nodeType !== Node.ELEMENT_NODE) at = at.parentElement;
            for (; at?.matches('ul, ol, table, thead, tbody, tr, pre, pre *'); at = at.parentElement) {
              const part = at.cloneNode(false), outer = document.createElement('div');
              part.append(...box.childNodes); outer.append(part); box = outer;
            }
            box.querySelectorAll('[data-line]').forEach(m => m.remove());
            box.querySelectorAll('input[type=checkbox]').forEach(b => b.replaceWith(b.checked ? '☑' : '☐'));
            box.querySelectorAll('a[href]:not([href^="#"])').forEach(a => a.setAttribute('href', a.href));
            box.querySelectorAll('img[src]').forEach(i => i.setAttribute('src', i.src));
            e.clipboardData.setData('text/html', box.innerHTML);
            e.clipboardData.setData('text/plain', s.toString());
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
