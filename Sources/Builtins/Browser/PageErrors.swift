// The errors of a page from this Mac, which the user is likely building: how many stand in its bar, and a click shows
// them over the field that sends them to an agent (PageWords.swift).
import AppKit
import DesignKit
import KelpKit
import WebKit

/// One error of a page, as often as it came.
struct PageError: Equatable, Sendable {
    /// `TypeError`, or the code a request failed with. Nothing when it has no name.
    let kind: String, words: String
    /// The file as the site serves it, with the line: `src/TideCard.tsx:41`.
    var place: String?
    var count = 1

    /// From what the page's script tells: a printed error, or a request with its status (`BrowserTab.watchJS`).
    init?(_ said: [String: Any], on site: String?) {
        switch said["k"] as? String {
        case "console" where said["level"] as? String == "error":
            self.init(printed: said["text"] as? String ?? "")
        case "net":
            let status = said["status"] as? Int ?? 0
            guard status == 0 || status >= 400 else { return nil }
            if (said["text"] as? String)?.hasPrefix("AbortError") == true { return nil }   // the page let go of it
            let url = URL(string: said["url"] as? String ?? "")
            let isHere = url?.host != nil && url.flatMap(Self.site) == site
            let address = isHere ? url?.path : url?.absoluteString
            self.init(
                kind: status == 0 ? Self.failed : String(status),
                words: "\(said["method"] as? String ?? "GET") \(address ?? "")")
        default: return nil
        }
    }
    init(kind: String = "", words: String, place: String? = nil) {
        (self.kind, self.words, self.place) = (kind, String(words.prefix(Self.most)), place)
    }
    init(printed text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        var first = lines.first ?? "", kind = ""
        if first.hasPrefix("Unhandled rejection: ") { first.removeFirst("Unhandled rejection: ".count) }
        // Without a stack the place stands at the end: "words (http://localhost/a.js:4)".
        var frames = lines.dropFirst().compactMap(Self.place)
        if let end = first.firstMatch(of: /\s\((https?:[^\s()]+:\d+)\)$/) {
            frames = [Self.place(String(end.1))].compactMap(\.self)
            first.removeSubrange(end.range)
        }
        if let named = first.wholeMatch(of: /([A-Z]\w*(?:Error|Exception)): (.*)/) {
            (kind, first) = (String(named.1), String(named.2))
        }
        // The user's own code, not the library it called.
        let own = frames.first { !$0.contains("node_modules/") && !$0.hasPrefix("@") }
        self.init(kind: kind, words: first, place: own ?? frames.first)
    }
    private static let most = 300, failed = "failed"

    static func site(_ url: URL) -> String { "\(url.host ?? ""):\(url.port ?? 0)" }
    /// The file and the line of a stack's frame, `show@http://localhost:5173/src/TideCard.tsx?t=17:41:13`. `*+` gives
    /// nothing back, so a long address with no line after it isn't read again from each of its letters.
    private static func place(_ frame: String) -> String? {
        guard let found = frame.firstMatch(of: /https?:\/\/[^\/\s]+\/([^\s?:]*+)[^\s:]*+:(\d+)(?::\d+)?$/) else {
            return nil
        }
        return (found.1.isEmpty ? "/" : String(found.1)) + ":" + found.2
    }

    /// The file's name alone, as there is room for it.
    var spot: String? { place.map { String($0.split(separator: "/").last ?? Substring($0)) } }
    var name: String {
        switch kind {
        case "": String(localized: "Error")
        case Self.failed: String(localized: "Failed")
        default: kind
        }
    }

    /// The same error again only counts.
    static func add(_ error: PageError, to all: inout [PageError]) {
        let again = all.firstIndex { ($0.kind, $0.words, $0.place) == (error.kind, error.words, error.place) }
        if let again { return all[again].count += 1 }
        if all.count < 100 { all.append(error) }   // a loop with a number in its words stays bounded
    }
    /// All of them, for an agent.
    static func told(_ errors: [PageError]) -> String {
        let lines = errors.prefix(30).map { error in
            let words = error.words.replacingOccurrences(of: "@", with: "")   // an agent opens the file named after it
            let what = [error.kind, words].filter { !$0.isEmpty }.joined(separator: ": ")
            let place = error.place.map { " (\($0))" } ?? ""
            return "- \(what)\(place)" + (error.count > 1 ? ", \(error.count) times" : "")
        }
        let rest = errors.count - lines.count
        return "I mean the errors it has (a line is that of the file as the page got it):\n"
            + (lines + (rest > 0 ? ["- and \(rest) more"] : [])).joined(separator: "\n")
    }
}

/// Collects them from the user's own page, while its address is on this Mac.
@MainActor
final class PageErrors: NSObject, WKScriptMessageHandler {
    private static let handler = "kelpErrors"
    /// Only what is printed as an error, and only on such a page: the web's own pages are left as they are.
    /// Limit: WebKit's inspector shows Kelp's line, not the page's, beside what `console.error` printed.
    private static let script = """
        if (/^(localhost|.+\\.localhost|127\\..+|0\\.0\\.0\\.0|\\[::1\\])$/.test(location.hostname)) {
        \(BrowserTab.watchJS(["error"], to: handler))
        }
        """
    private weak var tab: BrowserTab?
    private(set) var all: [PageError] = []
    let pill = TextButton("", symbol: "exclamationmark.triangle") {}

    func follow(_ tab: BrowserTab) {
        self.tab = tab
        pill.contentTintColor = .textRed
        pill.font = .ui(TextSize.row, weight: .semibold)
        pill.isHidden = true
        pill.toolTip = String(localized: "Show the errors of this page")
        pill.onClick = { [weak self] in self?.show() }
        let content = tab.web.configuration.userContentController
        content.add(WeakHandler(self), name: Self.handler)
        content.addUserScript(
            WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// Any site can post to the handler, but only one on this Mac is heard.
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let url = tab?.web.url, BrowserTab.loopback(url.absoluteString),
            let error = (message.body as? [String: Any]).flatMap({ PageError($0, on: PageError.site(url)) })
        else { return }
        PageError.add(error, to: &all)
        changed()
    }
    /// The tab goes to another page, or loads this one again.
    func left() {
        all = []
        changed()
    }
    private func changed() {
        pill.title = String(localized: "\(all.count) errors")
        pill.setAccessibilityLabel(pill.title)
        pill.isHidden = all.isEmpty
        tab?.words.errorsChanged(all)
    }

    /// Shows them under the pill, or closes them again.
    private func show() {
        guard let tab else { return }
        if tab.words.showsErrors { return tab.words.leave() }
        guard let target = tab.partTarget else { return NSSound.beep() }   // no project to start a chat in
        let under = tab.web.convert(pill.bounds, from: pill)
        tab.words.write(about: .errors(all), to: target, at: NSPoint(x: under.midX, y: 0))
    }
}

/// The list over the field: what each error is and says, and where or how often.
@MainActor
final class ErrorList: NSStackView {
    private static let most = 8

    init(_ errors: [PageError]) {
        super.init(frame: .zero)
        (orientation, alignment, spacing) = (.vertical, .leading, Metrics.gap)
        edgeInsets = NSEdgeInsets(
            top: Metrics.gapWide, left: Metrics.inset, bottom: Metrics.gapWide, right: Metrics.inset)
        for error in errors.prefix(errors.count > Self.most ? Self.most - 1 : Self.most) { addRow(row(error)) }
        let rest = errors.count - arrangedSubviews.count
        if rest > 0 { addRow(label(String(localized: "\(rest) more"), .secondaryLabelColor)) }
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    private func addRow(_ row: NSView) {
        addArrangedSubview(row)
        let sides = edgeInsets.left + edgeInsets.right
        row.widthAnchor.constraint(equalTo: widthAnchor, constant: -sides).isActive = true
    }
    private func row(_ error: PageError) -> NSView {
        let kind = label(error.name, .textRed, weight: .semibold), words = label(error.words, .labelColor)
        let times = error.count > 1 ? String(localized: "\(error.count) times") : nil
        let end = label([error.spot, times].compactMap(\.self).joined(separator: " · "), .secondaryLabelColor)
        end.isHidden = end.stringValue.isEmpty
        for part in [kind, end] { part.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal) }
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        words.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [kind, words, end])
        (row.spacing, row.distribution) = (Metrics.gap, .fill)
        row.toolTip = [error.words, error.place].compactMap(\.self).joined(separator: "\n")
        return row
    }
    private func label(_ words: String, _ color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: words)
        (label.font, label.textColor, label.lineBreakMode) = (
            .ui(TextSize.row, weight: weight), color, .byTruncatingTail
        )
        return label
    }
}
