import AppKit
import Core
import DesignKit

/// The question before comments and changes from a canvas go to an agent. It shows every word of the canvas's that the
/// agent will get, because a board's code can leave a comment or a change as the user does.
@MainActor
final class ClaudePageSheet: NSObject {
    /// What goes when the user sends it.
    private(set) var news: PageNews
    /// The requests taken away for good: they stand nowhere on the canvas, where the user could delete them.
    private(set) var removed: [String] = []
    let window = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: Metrics.sheetWidth, height: 10), styleMask: [.titled],
        backing: .buffered, defer: true)
    let send = NSButton(title: String(localized: "Send"), target: nil, action: nil)
    private let list = FillStack(), scroll = NSScrollView()
    private lazy var height = scroll.heightAnchor.constraint(equalToConstant: 0)
    /// The list scrolls past this height, so the buttons stay on a small screen.
    private static let tallest: CGFloat = 320
    private static let inside = Metrics.sheetWidth - 2 * Metrics.sheetInset

    init(_ news: PageNews, agent: String) {
        self.news = news
        super.init()
        let title = Self.words(String(localized: "Send to \(agent)?"), .ui(TextSize.body, weight: .semibold))
        let from = Self.words(
            String(localized: "From “\(news.title)” on claude.ai"), .ui(TextSize.caption), .secondaryLabelColor)
        let heading = NSStackView.column([title, from], spacing: Metrics.lineGap)
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 0
        list.fill = .fillRest
        list.layer?.cornerRadius = Metrics.radiusMD
        list.layer?.masksToBounds = true
        let page = FlippedView()
        page.pin(list)
        page.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = page
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        page.widthAnchor.constraint(equalToConstant: Self.inside).isActive = true
        height.isActive = true
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        (send.target, send.action, send.keyEquivalent) = (self, #selector(sent), "\r")
        let buttons = NSStackView(views: [NSView(), cancel, send])
        buttons.spacing = Metrics.gapWide
        window.contentView = SheetForm.stack(
            [heading, scroll, buttons], wide: [heading, scroll, buttons], width: Metrics.sheetWidth)
        fill()
    }

    /// Returns what the user sends, or nil.
    func run() async -> PageNews? { await runSheet(window) == .OK ? news : nil }

    @objc private func cancelled() { window.sheetParent?.endSheet(window, returnCode: .cancel) }
    @objc private func sent() { window.sheetParent?.endSheet(window, returnCode: .OK) }

    private func leaveOut(_ comment: PageComment) {
        news.comments.removeAll { $0.id == comment.id }
        if !comment.isOnPage { removed.append(comment.id) }
        fill()
    }

    private func fill() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rows = news.comments.map(row) + news.changes.map(row)
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let line = NSBox()
                line.boxType = .separator
                list.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: Self.inside).isActive = true
        }
        send.isEnabled = !news.isEmpty
        scroll.isHidden = news.isEmpty
        height.constant = min(list.fittingSize.height, Self.tallest)
        SheetForm.fit(window)
    }

    private func row(_ comment: PageComment) -> NSView {
        let place =
            comment.place.isEmpty
            ? String(localized: "Comment") : String(localized: "Comment on “\(comment.place)”")
        // Its words stay on the canvas unless they stand nowhere there.
        let tip = comment.isOnPage ? String(localized: "Leave Out") : String(localized: "Remove")
        let out = IconButton(.symbol("xmark"), tip: tip) { [weak self] in self?.leaveOut(comment) }
        return row(comment.words, place, picture: comment.picture.flatMap(NSImage.init(contentsOfFile:)), end: out)
    }

    private func row(_ change: PageChange) -> NSView {
        // A board in the canvas's list goes by its name, as one in a file of its own does.
        let isListed = change.file == "project/canvas.json" && change.part.hasPrefix("boards ")
        let file = isListed ? String(change.part.dropFirst("boards ".count)) : change.file.trimmed("project/")
        let place = String(localized: "Change to “\(file.trimmed(end: ".dc.html"))”")
        let isMove = isListed && change.words.wholeMatch(of: /[xy] \S+ → \S+(, [xy] \S+ → \S+)*/) != nil
        let part = isListed || change.part.isEmpty ? "" : change.part + ": "
        return row(isMove ? String(localized: "Moved: \(change.words)") : part + change.words, place)
    }

    private func row(_ words: String, _ place: String, picture: NSImage? = nil, end: NSView? = nil) -> NSView {
        let room = Self.inside - 2 * Metrics.inset - (end == nil ? 0 : Metrics.iconButton + Metrics.gapWide)
        let lines = [
            Self.words(words, .ui(TextSize.body), width: room),
            Self.words(place, .ui(TextSize.caption), .secondaryLabelColor, width: room)
        ]
        var parts: [NSView] = lines
        if let picture {
            let view = NSImageView(image: picture)
            view.imageScaling = .scaleProportionallyDown
            view.imageAlignment = .alignTopLeft
            view.widthAnchor.constraint(equalToConstant: room).isActive = true
            view.heightAnchor.constraint(
                equalToConstant: min(picture.size.height * min(1, room / max(picture.size.width, 1)), room)
            ).isActive = true
            parts.insert(view, at: 1)
        }
        let row = NSStackView.column(parts, spacing: Metrics.lineGap)
        row.edgeInsets = NSEdgeInsets(
            top: Metrics.gapWide, left: Metrics.inset, bottom: Metrics.gapWide, right: Metrics.inset)
        if let end {
            row.addSubview(end)
            end.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                end.topAnchor.constraint(equalTo: row.topAnchor, constant: Metrics.gap),
                end.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -Metrics.gapWide)
            ])
        }
        return row
    }

    /// Whole at any length: nothing that goes is cut.
    private static func words(
        _ text: String, _ font: NSFont, _ color: NSColor = .labelColor, width: CGFloat = inside
    ) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        (field.font, field.textColor, field.preferredMaxLayoutWidth) = (font, color, width)
        return field
    }
}

extension String {
    fileprivate func trimmed(_ start: String = "", end: String = "") -> String {
        let from = hasPrefix(start) ? dropFirst(start.count) : self[...]
        return String(from.hasSuffix(end) ? from.dropLast(end.count) : from)
    }
}
