import Foundation

extension MarkdownHTML {
    /// The colours of the page around what's drawn: the preview's own when `page` is nil.
    public typealias ObjectLook = (dark: Bool, page: (background: String, text: String)?, link: String)

    /// A page of the things an editor's page draws whole (`PageMap.Object`), one under another, each in a box of its
    /// own (`section`, `width` wide) and as wide as it wants to be: the editor takes a picture of each. `definitions`
    /// are the document's link definitions, which any of them can use, and `link` the colour links have on the page
    /// around them, whose `text` has this size and line height. `readsFiles`: whether one shows something from the
    /// disk. `inked`: diagrams are in the page's text colour, and each thing is as wide as it is, however wide. An
    /// agent wrote them, maybe with words it read somewhere, so nothing in them reaches the web or the disk.
    public static func objects(
        _ objects: [(source: String, width: Double)], definitions: String, baseURL: URL?, look: ObjectLook,
        text: (size: Double, line: Double) = (16, 28), inked: Bool = false
    ) -> (html: String, scripts: [String], readsFiles: Bool) {
        let body = objects.map { object in
            "<section style=\"width:\(object.width)px\">\(render(object.source + "\n\n" + definitions))</section>"
        }.joined(separator: "\n")
        let style = """
            <style>
            :root,:root.dark{--link:\(esc(look.link))}
            body{background:none;min-height:0}
            .markdown-body{max-width:none;margin:0;padding:0;font-size:\(text.size)px}
            section{display:flow-root;margin:0 0 32px;line-height:\(text.line / text.size)}
            section>*{margin-top:0!important;margin-bottom:0!important}
            section>*+*{margin-top:14px!important}
            section>table{overflow:visible}
            \(inked ? inkedCSS : "")
            </style>
            """
        let sources = objects.map(\.source).joined(separator: "\n"),
            diagrams = mermaid(
                for: sources, dark: look.dark,
                ink: inked ? look.page.map { ($0.background, $0.text, text.size) } : nil)
        return (
            self.page(
                body: style + body, baseURL: baseURL, dark: look.dark, page: look.page, reading: true,
                loadsNothing: inked),
            [diagrams, math(for: body)].compactMap { $0 },
            // A diagram shows a picture with `img:` or a tag of its own, and is an error without it.
            !inked
                && (body.range(of: fromDisk, options: .regularExpression) != nil
                    || diagrams != nil && sources.range(of: "img", options: .caseInsensitive) != nil)
        )
    }
    private static let inkedCSS = """
        .kelp-math-display,.katex-display{display:inline-block;margin:0}
        .mermaid>svg[aria-roledescription=pie]{height:270px;width:auto!important;max-width:none!important}
        """
    /// A picture that may not be from the web. `HTMLWriter` lets nothing else through that is read from the disk, and
    /// writes every attribute so.
    private static let fromDisk = #"src="(?!https?:|data:)|srcset="#

    /// The JavaScript that says where each object of `objects` is once its diagrams and pictures are in: the box of
    /// what it shows, then its links, each with its address and boxes. A picture that doesn't come in `wait`
    /// milliseconds is drawn without. With `inked` only the diagrams and formulas themselves count, one that couldn't
    /// be drawn has no box, and one in a line of words says where that line is (`base`).
    public static let objectBoxes = """
        const late = new Promise(r => setTimeout(r, wait));
        // The formulas' letters are in once a layout has asked for their fonts.
        const drawn = async () => {
          await globalThis.kelpDiagrams;
          document.body.getBoundingClientRect();
          await document.fonts.ready;
        };
        const pictures = [...document.images].filter(i => !i.complete)
          .map(i => new Promise(r => { i.onload = i.onerror = r; }));
        await Promise.race([Promise.all([drawn(), ...pictures]), late]);
        // In a table with no room for them, the cells kept on one line wrap too.
        document.querySelectorAll('section>table').forEach(t => {
          if (t.scrollWidth > t.clientWidth) t.querySelectorAll('[nowrap]').forEach(c => c.removeAttribute('nowrap'));
        });
        return [...document.querySelectorAll('section')].map(s => {
          if (inked && s.querySelector('.katex-error, .error-icon, .mermaid:not(:has(svg))')) return {};
          let base = null;
          const formula = inked && s.querySelector('.kelp-math');
          if (formula) {
            const line = document.createElement('span'); line.style.display = 'inline-block';
            formula.after(line);
            base = line.getBoundingClientRect().bottom;
          }
          const drawn = inked ? '.mermaid > svg, .katex-base' : '*';
          const all = [...s.querySelectorAll(drawn)].map(e => e.getBoundingClientRect())
            .filter(r => r.width && r.height);
          const own = s.getBoundingClientRect();
          const right = Math.max(own.left, ...all.map(r => r.right));
          const bottom = Math.max(own.top, ...all.map(r => r.bottom));
          const links = [...s.querySelectorAll('a[href]')].flatMap(a => [...a.getClientRects()].map(r =>
            ({ address: a.getAttribute('href'), box: [r.left - own.left, r.top - own.top, r.width, r.height] })));
          return { box: [own.left, own.top, right - own.left, bottom - own.top], links, base };
        });
        """

    /// The name a heading has in a link to it (`#before-launch`), as the page writes it.
    static func slug(_ words: String) -> String {
        var name = ""
        for character in words.lowercased() {
            if character.isLetter || character.isNumber || character == "-" || character == "_" {
                name.append(character)
            } else if character == " " {
                name.append("-")
            }
        }
        return name
    }
}

extension PageMap {
    /// Where the heading a link's `#name` leads to is.
    public func heading(named name: String, in text: String) -> Int? {
        let units = text as NSString
        var seen: [String: Int] = [:]
        for row in rows {
            guard case .heading = row.kind else { continue }
            var words = ""
            for at in row.text.location..<NSMaxRange(row.text) where !isHidden(at) {
                words.append(units.substring(with: NSRange(location: at, length: 1)))
            }
            let base = MarkdownHTML.slug(words), count = seen[base, default: 0]
            seen[base] = count + 1
            if (count == 0 ? base : "\(base)-\(count)") == name { return row.text.location }
        }
        return nil
    }

    /// The links' definitions, for what's drawn apart from the rest of the text. Not its footnotes: they'd be drawn
    /// too.
    public func definitions(in text: String) -> String {
        rows.filter { $0.kind == .source }.map { (text as NSString).substring(with: $0.text) }
            .filter { !$0.hasPrefix("[^") }.joined(separator: "\n")
    }
}
