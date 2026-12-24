extension MarkdownHTML {
    /// A document's page: a narrow column of loose lines under small bold headings. A grid of dots, one to a line of
    /// text, fills the margins and fades out before the words, so a pane with no margins has none. A table wider than
    /// the column runs on over the right margin, up to the pane's edge (or the marks' column, `--column` wide), before
    /// it scrolls.
    static let readingCSS = """
        :root{--dot:rgba(0,0,0,.13)}
        @media (prefers-color-scheme:dark){:root{--dot:rgba(255,255,255,.11)}}
        :root.dark{--dot:rgba(255,255,255,.11)}
        body{min-height:100vh;background:
        linear-gradient(90deg,transparent,var(--bg) 72px,var(--bg) calc(100% - 72px),transparent)
        50% 0/864px 100% no-repeat,
        radial-gradient(circle,var(--dot) 1px,transparent 1.4px) 50% 0/28px 28px}
        .markdown-body{max-width:752px;padding:72px 16px 80px;line-height:1.75}
        p,blockquote,ul,ol,table,pre{margin-bottom:14px}
        h1,h2,h3,h4,h5,h6{margin:28px 0 7px;padding:0;border:0;font-weight:700;line-height:28px;letter-spacing:-.01em}
        h1{font-size:1.5em;margin-bottom:14px}h2{font-size:1.2em}h3{font-size:1.05em}h4{font-size:1em}
        .markdown-body>table{max-width:calc(50% + (100vw - var(--column,0px))/2 - 16px);background:var(--bg)}
        @media (max-width:760px){.markdown-body{padding:28px 16px 32px}}
        @media print{body{background:none}.markdown-body>table{max-width:100%}}
        """
}
