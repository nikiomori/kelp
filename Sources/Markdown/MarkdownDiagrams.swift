import Foundation

extension MarkdownHTML {
    /// Returns the JavaScript that draws the ```mermaid blocks in the page with the bundled mermaid (no network), or
    /// nil when there are none. It runs beside the page, as `scrollSync` does, and `dark` picks mermaid's dark theme.
    /// `ink`: the page's colours and the size of its words, for a diagram drawn in those alone.
    public static func mermaid(
        for md: String, dark: Bool, ink: (background: String, text: String, size: Double)? = nil
    ) -> String? {
        guard md.contains("```mermaid") || md.contains("~~~mermaid"), let js = mermaidJS else { return nil }
        let theme = "theme: '\(dark ? "dark" : "default")'"
        return js + """

            mermaid.initialize({startOnLoad: false, securityLevel: 'strict', \(ink.map(inked) ?? theme)});

            """ + mermaidRun
    }

    /// Mermaid's settings for lines and words in `ink.text` on `ink.background`. What it tells apart by hue (a pie's
    /// parts, a timeline's) is in shades between the two.
    private static func inked(_ ink: (background: String, text: String, size: Double)) -> String {
        let shades = (0..<12).map { "mix(\([0.3, 0.12, 0.45, 0.2, 0.38, 0.16][$0 % 6]))" }
        let same = [
            "ink": [
                "primaryTextColor", "primaryBorderColor", "secondaryTextColor", "secondaryBorderColor",
                "tertiaryTextColor", "tertiaryBorderColor", "lineColor", "textColor", "nodeBorder", "clusterBorder",
                "noteTextColor", "noteBorderColor", "actorBorder", "actorTextColor", "signalColor", "signalTextColor",
                "labelBoxBorderColor", "pieTitleTextColor", "pieSectionTextColor", "pieLegendTextColor",
                "pieStrokeColor", "pieOuterStrokeColor", "taskTextColor", "taskTextOutsideColor", "taskBorderColor",
                "critBorderColor", "commitLabelColor", "tagLabelColor", "tagLabelBorder"
            ],
            "page": [
                "background", "primaryColor", "secondaryColor", "tertiaryColor", "mainBkg", "clusterBkg",
                "edgeLabelBackground", "noteBkgColor", "actorBkg", "labelBoxBkgColor", "attributeBackgroundColorOdd",
                "attributeBackgroundColorEven", "rowOdd", "rowEven", "commitLabelBackground", "tagLabelBackground"
            ]
        ].map { colour, names in names.map { "\($0): \(colour)" }.joined(separator: ", ") }
        var told = shades.enumerated().map { "pie\($0 + 1): \($1), cScale\($0): \($1), cScaleLabel\($0): ink" }
        told += (0..<8).map { "git\($0): \(shades[$0]), gitInv\($0): ink, gitBranchLabel\($0): ink" }
        // A pie is drawn 450 high whatever is asked, and shown in 270.
        let size = ink.size - 1, pie = size / 0.6
        return """
            theme: 'base', gantt: {useWidth: 640, fontSize: \(size - 1), sectionFontSize: \(size - 1),
              axisFormat: '%m-%d'},
            flowchart: {padding: 10, nodeSpacing: 36, rankSpacing: 44, minNodeWidth: 0}, state: {minNodeWidth: 0},
            sequence: {actorFontSize: \(size), messageFontSize: \(size), noteFontSize: \(size), height: 44,
              actorMargin: 36, mirrorActors: false},
            themeCSS: '.node rect, rect.actor { rx: 7px; ry: 7px }',
            themeVariables: (() => {
              const ink = '\(ink.text)', page = '\(ink.background)';
              const mix = part => '#' + [1, 3, 5].map(at => {
                const [from, to] = [page, ink].map(c => parseInt(c.substr(at, 2), 16));
                return Math.round(from + (to - from) * part).toString(16).padStart(2, '0');
              }).join('');
              return { fontFamily: '-apple-system, sans-serif', fontSize: '\(size)px', pieOpacity: 1,
                pieTitleTextSize: '\(pie * 1.1)px', pieSectionTextSize: '\(pie)px', pieLegendTextSize: '\(pie)px',
                taskBkgColor: mix(0.2), activeTaskBkgColor: mix(0.3), doneTaskBkgColor: mix(0.1),
                critBkgColor: mix(0.45), sectionBkgColor: mix(0.06), dropShadow: 'none',
                xyChart: { plotColorPalette: [mix(0.3), ink, mix(0.45), mix(0.7)].join() },
                \((same + told).joined(separator: ", ")) };
            })()
            """
    }

    /// Draws the page's mermaid blocks again after the page's body is replaced, with the mermaid script already in the
    /// page. `kelpDiagrams` is there once the last of them is.
    public static let mermaidRun = """
        document.querySelectorAll('pre > code.language-mermaid').forEach(c => {
          const d = document.createElement('div'); d.className = 'mermaid'; d.textContent = c.textContent;
          c.parentElement.replaceWith(d);
        });
        // A broken diagram shows mermaid's own error in its place.
        globalThis.kelpDiagrams = mermaid.run().catch(() => {});
        """
}
