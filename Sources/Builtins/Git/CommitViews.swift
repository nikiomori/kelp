// The views of the commit history: a commit's row with its badges, and the lane graph beside it.
import AppKit
import Core
import DesignKit
import KelpKit

/// A commit's row in the graph. Its views are made once, and `show` sets everything it shows, because the outline
/// hands a row that scrolled away to the commit scrolling in.
final class CommitCell: NSTableCellView, Hoverable {
    private static let markColumn: CGFloat = 13   // a commit's mark
    static let id = NSUserInterfaceItemIdentifier("scm.commit")
    private let subject = NSTextField(labelWithString: ""), up = NSImageView(), graph = GraphView()
    /// The red "!" before the words of a breaking change ("feat!:").
    private let bang = NSTextField(labelWithString: "!"), mark = NSImageView()
    private let scope = NSTextField(labelWithString: ""), date = NSTextField(labelWithString: "")
    private let row = NSStackView()
    /// The commit's branches and tags, on a line of their own under its words, so the words keep the row's room.
    private let refsRow = NSStackView()
    private var badges: [NSView] = [], refs: [String]?
    private var graphWidth: NSLayoutConstraint?
    /// Counts the calls to `show`, so a landing or arrival timed for the commit shown before doesn't play on the next.
    private var shown = 0
    /// Called when the pointer came onto or left the row, so the commit's card follows it.
    var onHover: ((Bool) -> Void)?
    func setHover(_ on: Bool) { onHover?(on) }

    /// The height of the commit's line. A commit with a branch or tag has them on a second line under it.
    static var lineHeight: CGFloat { TextSize.of(Metrics.row) }
    static func height(_ refs: [String]) -> CGFloat {
        labels(refs).isEmpty ? lineHeight : TextSize.of(Metrics.rowTwoLine)
    }

    /// The scope, shown while the row can spare the room. In a narrow panel the subject keeps it.
    private var scopeLabel: NSTextField?
    override func layout() {
        scopeLabel?.isHidden = bounds.width < TextSize.of(340)
        super.layout()
    }

    /// The hash of the row's commit, used to follow it across a rebuild.
    private(set) var commitHash = ""
    init() {
        super.init(frame: .zero)
        identifier = Self.id
        graph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(graph)
        subject.textColor = .labelColor
        subject.lineBreakMode = .byTruncatingTail
        subject.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        bang.font = .ui(TextSize.row, weight: .semibold)
        bang.textColor = .secondaryLabelColor   // a kind of commit, not a failure: grey, its weight keeps it apart
        bang.setAccessibilityLabel(String(localized: "Breaking change"))
        // The mark has one colour in the list, so the subjects lead; the card under the pointer shows the type's own.
        mark.symbolConfiguration = .chrome(Metrics.iconSmall)
        mark.contentTintColor = .secondaryLabelColor
        mark.widthAnchor.constraint(equalToConstant: Self.markColumn).isActive = true
        scope.font = .ui(TextSize.caption)
        scope.textColor = .secondaryLabelColor
        scope.lineBreakMode = .byTruncatingTail
        scope.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        scope.widthAnchor.constraint(lessThanOrEqualToConstant: TextSize.of(80)).isActive = true
        date.font = .uiDigits(TextSize.caption)
        date.textColor = .secondaryLabelColor
        // A commit not on the remote yet gets an arrow before its time, as in GitHub Desktop.
        up.image = .symbol("arrow.up", String(localized: "Not pushed yet"))
        up.symbolConfiguration = .chrome(Metrics.iconTiny)
        up.contentTintColor = .secondaryLabelColor
        up.toolTip = String(localized: "Not pushed yet")
        for view in [mark, bang, subject, NSView(), scope, up, date] { row.addArrangedSubview(view) }
        row.spacing = Metrics.gap
        row.alignment = .centerY
        row.setCustomSpacing(2, after: bang)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        refsRow.spacing = 4
        refsRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(refsRow)
        let width = graph.widthAnchor.constraint(equalToConstant: 0)
        graphWidth = width
        NSLayoutConstraint.activate([
            graph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: GraphView.leading),
            graph.topAnchor.constraint(equalTo: topAnchor),
            graph.bottomAnchor.constraint(equalTo: bottomAnchor), width,
            row.leadingAnchor.constraint(equalTo: graph.trailingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.inset),
            row.topAnchor.constraint(equalTo: topAnchor), row.heightAnchor.constraint(equalToConstant: Self.lineHeight),
            refsRow.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            refsRow.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
            refsRow.topAnchor.constraint(equalTo: row.bottomAnchor, constant: -Metrics.lineGap)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// `pushed` is nil without a remote, and a commit not pushed yet has an arrow before its time. A commit that just
    /// reached the remote (`landsAfter`) starts as it was and lands after that many seconds.
    func show(
        _ commit: GraphCommit, graphWidth width: CGFloat, isHead: Bool, pushed: Bool?, landsAfter delay: Double? = nil,
        arrivesAfter arrival: Double? = nil
    ) {
        shown += 1
        let ticket = shown, parsedSubject = CommitSubject(commit.subject), unpushed = pushed == false
        commitHash = commit.hash
        settle()
        if let arrival, !Motion.reduced {
            alphaValue = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.settle + arrival) { [weak self] in
                if self?.shown == ticket { self?.arrive() }
            }
        }
        graph.commit = commit
        graph.isHead = isHead
        graph.needsDisplay = true
        graphWidth?.constant = width
        subject.stringValue = parsedSubject.text
        subject.font = .ui(TextSize.row, weight: isHead ? .medium : .regular)   // 600 is kept for news
        bang.isHidden = !parsedSubject.breaking
        let typeMark = Self.mark(parsedSubject, merge: commit.parents.count > 1)
        mark.image = typeMark.map { .symbol($0, parsedSubject.type ?? String(localized: "Merge commit")) }
        mark.isHidden = typeMark == nil
        scope.stringValue = parsedSubject.scope ?? ""
        date.stringValue = Self.relative(commit.date)
        up.isHidden = !unpushed && delay == nil
        if let delay {
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.settle + delay) { [weak self] in
                if self?.shown == ticket { self?.land() }
            }
        }
        showBadges(commit.refs)
        // The card (CommitCard) shows all this to the pointer, and VoiceOver reads it here.
        let when = Date(timeIntervalSince1970: commit.date).formatted(date: .abbreviated, time: .shortened)
        setAccessibilityHelp(
            "\(commit.subject)\n\n\(commit.author) · \(when)\n\(commit.hash.prefix(10))"
                + (commit.refs.isEmpty ? "" : "\n" + commit.refs.joined(separator: ", "))
                + (unpushed ? "\n" + String(localized: "Not pushed yet") : ""))
    }

    /// Stops what the row did for the commit it showed before: its arrival, or its arrow's landing or pulse.
    private func settle() {
        alphaValue = 1
        layer?.removeAllAnimations()
        up.removeAllSymbolEffects()
        up.layer?.removeAnimation(forKey: "land")
        up.alphaValue = 1
    }

    /// The branches and tags go on the second line, so the commit's own line is the same with or without them.
    private func showBadges(_ refs: [String]) {
        if refs != self.refs {
            self.refs = refs
            badges.forEach { $0.removeFromSuperview() }
            badges = Self.badges(refs)
            for badge in badges { refsRow.addArrangedSubview(badge) }
        }
        refsRow.isHidden = badges.isEmpty
        scopeLabel = scope
        scope.isHidden = bounds.width < TextSize.of(340)
    }

    /// A commit new in the graph comes in from above its place, which is where new commits come from.
    private func arrive() {
        slide(from: NSPoint(x: placeInWindow.x, y: placeInWindow.y + Metrics.row))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.appear
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    /// Pulses the arrows of the commits on their way while the push runs.
    func pulse(_ on: Bool) {
        guard !up.isHidden else { return }
        if on, !Motion.reduced { up.addSymbolEffect(.pulse, options: .repeating) } else { up.removeAllSymbolEffects() }
    }

    /// When the commit just reached the remote, its arrow hops up and fades.
    private func land() {
        guard !Motion.reduced else {
            up.alphaValue = 0
            return
        }   // with reduced motion, there is no hop and no fade
        up.addSymbolEffect(.bounce.up)
        up.wantsLayer = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + Motion.fast
        fade.duration = Motion.appear
        fade.fillMode = .backwards
        up.layer?.add(fade, forKey: "land")
        up.alphaValue = 0
    }

    /// The commit's type as an SF Symbol, drawn in the secondary label colour: the shape names the type, and colour
    /// stays for state. A merge without a type gets git's merge mark, and any other subject gets none.
    static func mark(_ commitSubject: CommitSubject, merge: Bool) -> String? {
        switch commitSubject.type {
        case "feat": "sparkle"
        case "fix": "ladybug"
        case "refactor": "arrow.triangle.2.circlepath"
        case "perf": "bolt"
        case "docs": "doc.text"
        case "test": "flask"
        case "build", "ci": "hammer"
        case "chore": "wrench.adjustable"
        case "style": "paintbrush"
        case "revert": "arrow.uturn.backward"
        default: merge ? "arrow.triangle.merge" : nil
        }
    }

    /// The first branch or tag, then how many more (their names in its tooltip). In the commit's line they leave the
    /// words their room.
    static func badges(_ refs: [String]) -> [NSView] {
        let out = labels(refs)
        var views: [NSView] = out.prefix(1).map {
            let badge = Badge(text: $0.0, color: $0.1, strong: $0.2)
            // On its own line the name has the row's width; only a name longer than that ends in "…".
            badge.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return badge
        }
        if out.count > 1 {
            let more = Badge(text: "+\(out.count - 1)", color: .secondaryLabelColor, strong: false)
            more.toolTip = out.dropFirst().map(\.0).joined(separator: "\n")
            views.append(more)
        }
        return views
    }

    /// Local branches and tags (HEAD's branch first). A remote ref shows only when there is no local branch of that
    /// name. The branches in `emphasis` are drawn stronger, because with Graphite the accent's grey was the remote's
    /// and "main" read as "origin/main".
    static func labels(_ refs: [String]) -> [(String, NSColor, Bool)] {
        var out: [(String, NSColor, Bool)] = []
        let locals = Set(
            refs.compactMap { r -> String? in
                if r.hasPrefix("HEAD -> ") { return String(r.dropFirst(8)) }
                return r.hasPrefix("tag: ") || r.contains("/") || r == "HEAD" ? nil : r
            })
        for ref in refs where !ref.hasSuffix("/HEAD") {   // origin/HEAD only repeats origin/main
            if ref.hasPrefix("HEAD -> ") {
                out.insert((String(ref.dropFirst(8)), .emphasis, true), at: 0)
            } else if ref == "HEAD" {
                out.insert(("HEAD", .emphasis, true), at: 0)
            } else if ref.hasPrefix("tag: ") {
                out.append((String(ref.dropFirst(5)), .secondaryLabelColor, false))   // orange is for what waits for you
            } else if ref.contains("/") {
                if !locals.contains(String(ref.drop { $0 != "/" }.dropFirst())) {
                    out.append((ref, .secondaryLabelColor, false))
                }
            } else {
                out.append((ref, .emphasis, false))
            }
        }
        return out
    }

    static func relative(_ seconds: Double) -> String {
        let age = Date().timeIntervalSince1970 - seconds
        switch age {
        // "now", "4m", "2h", "3d" in the user's language
        case ..<(86400 * 7): return shortAgo(Date(timeIntervalSince1970: seconds))
        default:
            let date = Date(timeIntervalSince1970: seconds)
            let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            return sameYear
                ? date.formatted(.dateTime.month(.abbreviated).day())
                : date.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }
}

/// A small rounded label for a branch or tag.
final class Badge: NSView {
    private let text: NSAttributedString
    private let color: NSColor
    init(text: String, color: NSColor, strong: Bool) {
        self.color = color
        let middle = NSMutableParagraphStyle()
        middle.lineBreakMode = .byTruncatingMiddle   // a branch is cut in the middle, as Finder cuts a name
        self.text = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.ui(TextSize.micro, weight: strong ? .semibold : .medium),
                .foregroundColor: color, .paragraphStyle: middle
            ])
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.init(300), for: .horizontal)
        toolTip = text
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The chip grows with Text size, as the words in it do.
    override var intrinsicContentSize: NSSize {
        NSSize(width: min(ceil(text.size().width) + 2 * Metrics.gap, 110), height: TextSize.of(16))
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.fillTint(color).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Metrics.radiusXS, yRadius: Metrics.radiusXS).fill()
        let width = bounds.width - 2 * Metrics.gap
        text.draw(
            with: NSRect(
                x: Metrics.gap, y: (bounds.height - text.size().height) / 2, width: width, height: text.size().height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// One row of the history graph: lines from the row above to the dot, and from the dot to the row below.
final class GraphView: NSView {
    static let maxLanes = 6
    static let step: CGFloat = 11, inset: CGFloat = 7
    /// Where a commit's graph starts in its row: at the panel's inset, so the subjects start under the section's title.
    static let leading = Metrics.inset
    static let colors: [NSColor] = [
        .systemBlue, .systemPurple, .systemOrange, .systemTeal, .systemPink, .systemGreen, .systemIndigo, .systemBrown
    ]
    static func width(lanes: Int) -> CGFloat { inset * 2 + CGFloat(max(lanes, 1) - 1) * step }
    static func x(_ lane: Int) -> CGFloat { inset + CGFloat(lane) * step }
    static func color(_ lane: Int) -> NSColor { colors[lane % colors.count] }

    var commit: GraphCommit?
    var isHead = false
    /// Under an expanded commit, only these lanes are drawn, straight down.
    var through: [Int]?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if let through {
            for lane in through {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: Self.x(lane), y: 0))
                path.line(to: NSPoint(x: Self.x(lane), y: bounds.height))
                path.lineWidth = 1.5
                Self.color(lane).setStroke()
                path.stroke()
            }
            return
        }
        guard let commit else { return }
        let mid = min(bounds.height, CommitCell.lineHeight) / 2   // on the commit's words, above its branch line
        func segment(_ lanes: [Int], from y0: CGFloat, to y1: CGFloat, color: NSColor) {
            guard lanes.count == 2 else { return }
            let x0 = Self.x(lanes[0]), x1 = Self.x(lanes[1]), path = NSBezierPath()
            path.move(to: NSPoint(x: x0, y: y0))
            if x0 == x1 {
                path.line(to: NSPoint(x: x1, y: y1))
            } else {
                path.curve(
                    to: NSPoint(x: x1, y: y1), controlPoint1: NSPoint(x: x0, y: (y0 + y1) / 2),
                    controlPoint2: NSPoint(x: x1, y: (y0 + y1) / 2))
            }
            path.lineWidth = 1.5
            color.setStroke()
            path.stroke()
        }
        for l in commit.top { segment(l, from: 0, to: mid, color: Self.color(l[0])) }
        for lanes in commit.bottom {
            segment(lanes, from: mid, to: bounds.height, color: Self.color(lanes.count == 2 ? lanes[1] : commit.lane))
        }
        let center = Self.x(commit.lane), col = Self.color(commit.lane)
        if isHead {
            let ring = NSBezierPath(ovalIn: NSRect(x: center - 4.5, y: mid - 4.5, width: 9, height: 9))
            NSColor.windowBackgroundColor.setFill()
            ring.fill()
            ring.lineWidth = 2
            col.setStroke()
            ring.stroke()
        } else {
            col.setFill()
            NSBezierPath(ovalIn: NSRect(x: center - 3.5, y: mid - 3.5, width: 7, height: 7)).fill()
        }
    }
}
