import AppKit
import Core
import DesignKit
import KelpKit

/// What the bar of a claude.ai page says and offers, the same whether Kelp draws it (while the page is only read) or
/// it is drawn in the page editor's bar (`ClaudePageScript`).
struct ClaudePageFacts: Equatable {
    /// What stands in the editor's place: its button with what it weighs, its download, or that it failed.
    enum Editor: Equatable {
        case unknown, missing(bytes: Int), coming(done: Int, total: Int), failed(String), here
    }
    var kind = "", place = "", agent = "", agentTip = ""
    var editor = Editor.unknown
    var canvas = false
    /// What waits on a canvas for the user to send it, and whether an agent has published the page since.
    var comments = 0, changes = 0, newer = false
    /// Whether there is a chat to go to.
    var hasChat = false

    var getTitle: String? {
        guard case .missing(let weight) = editor else { return nil }
        let size = Self.megabytes(weight)
        return canvas ? String(localized: "Comment and Edit · \(size)") : String(localized: "Comment · \(size)")
    }
    /// Whole megabytes: "39 MB".
    static func megabytes(_ count: Int) -> String {
        bytes(Int((Double(count) / 1_000_000).rounded()) * 1_000_000, file: true)
    }
    /// What goes is shown before it does.
    var sendTitle: String? {
        switch (comments, changes) {
        case (0, 0): nil
        case (0, _): String(localized: "Send \(changes) Changes…")
        case (_, 0): String(localized: "Send \(comments) Comments…")
        default: String(localized: "Send All…")
        }
    }
    mutating func count(_ news: PageNews) {
        (comments, changes, newer) = (news.comments.count, news.changes.count, news.newer)
    }
}

/// The bar over a claude.ai page while it is only read: the page's kind, where it is, the button that fetches the
/// editor and how far that has come, the chat that made the page, and ⋯.
@MainActor
final class ClaudePageBar {
    private let kind = NSTextField.label("", font: .ui(TextSize.row, weight: .medium))
    private let place = NSTextField.label("", font: .ui(TextSize.row), color: .secondaryLabelColor)
    private let failure = NSTextField.label("", font: .ui(TextSize.row), color: .systemRed)
    private let progress = NSTextField.label("", font: .uiDigits(TextSize.row))
    private let ring = DownloadRing()
    let get = TextButton(""), again = TextButton(String(localized: "Try Again")), author = TextButton("")
    let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
    private(set) lazy var view = Bar.content([kind, place], [failure, ring, progress, get, again, author, more])
    /// The room the bar has.
    var width = CGFloat.infinity { didSet { if width != oldValue { fit() } } }

    init() {
        get.isMain = true
        author.imageHugsTitle = true
        for words in [kind, place, failure, progress] {
            words.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        }
    }

    func show(_ facts: ClaudePageFacts, icon: NSImage?) {
        kind.stringValue = facts.kind
        place.stringValue = facts.place
        author.title = facts.agent
        author.image = icon
        author.toolTip = facts.agentTip
        author.isHidden = !facts.hasChat
        get.isHidden = facts.getTitle == nil
        get.title = facts.getTitle ?? ""
        failure.isHidden = true
        for part in [ring, progress] as [NSView] { part.isHidden = true }
        again.isHidden = true
        switch facts.editor {
        case .coming(let done, let total):
            ring.share = total > 0 ? Double(done) / Double(total) : 0
            progress.stringValue = Self.progress(done, total)
            for part in [ring, progress] as [NSView] { part.isHidden = false }
        case .failed(let why):
            failure.stringValue = String(localized: "Couldn’t download")
            failure.toolTip = why
            failure.isHidden = false
            again.isHidden = false
        case .unknown, .missing, .here: break
        }
        fit()
    }

    /// Words show whole or not at all. With little room the agent is its logo alone, then the page's place goes, then
    /// its kind; how the download goes always shows. The editor's bar does the same (`ClaudePageScript`).
    private func fit() {
        (author.isGlyph, place.isHidden, kind.isHidden) = (false, false, false)
        let steps = [
            { self.author.isGlyph = self.author.image != nil }, { self.place.isHidden = true },
            { self.kind.isHidden = true }
        ]
        for step in steps where needed > width { step() }
    }
    private var needed: CGFloat {
        let parts = ([kind, place, failure, ring, progress, get, again, author, more] as [NSView]).filter {
            !$0.isHidden
        }
        let agent = author.isGlyph ? author.widths.glyph : author.widths.words
        let words = parts.map { $0 === author ? agent : $0.intrinsicContentSize.width }
        return words.reduce(0, +) + CGFloat(parts.count) * Metrics.gapWide + 2 * Metrics.inset
    }

    /// "12 of 39 MB": one unit, as both are of one file.
    static func progress(_ done: Int, _ total: Int) -> String {
        String(localized: "\(done / 1_000_000) of \(ClaudePageFacts.megabytes(total))")
    }
}

/// What a claude.ai page's tab shows its parts in: says how wide it is.
@MainActor
final class ClaudePageRoom: NSView {
    var onWidth: (CGFloat) -> Void = { _ in }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        onWidth(size.width)
    }
}

/// How far a download has come, as a ring that fills.
@MainActor
final class DownloadRing: NSView {
    var share = 0.0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue(share)
        }
    }
    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: Metrics.mark, height: Metrics.mark) }
    override func draw(_ dirtyRect: NSRect) {
        let line = Metrics.mark / 7, box = bounds.insetBy(dx: line, dy: line)
        let track = NSBezierPath(ovalIn: box), done = NSBezierPath()
        done.appendArc(
            withCenter: NSPoint(x: box.midX, y: box.midY), radius: box.width / 2, startAngle: 90,
            endAngle: 90 - 360 * min(max(share, 0.001), 1), clockwise: true)
        for (path, color) in [(track, NSColor.fillSelected), (done, .labelColor)] {
            path.lineWidth = line
            color.setStroke()
            path.stroke()
        }
    }
}
