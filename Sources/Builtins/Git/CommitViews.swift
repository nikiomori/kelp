// The views of the commit history: a commit's row with its badges, and the lane graph beside it.
import AppKit
import Core
import DesignKit
import KelpKit

/// Where a commit stands to the branch checked out: in it, coming with a pull from `from` (a remote, "origin"), or
/// another branch's, which neither a pull nor a push moves.
enum CommitPlace: Equatable {
    case branch, incoming(from: String), elsewhere
}

/// A commit's row in the graph. Its views are made once, and `show` sets everything it shows, because the outline
/// hands a row that scrolled away to the commit scrolling in.
final class CommitCell: NSTableCellView, Hoverable {
    private static let markColumn: CGFloat = 13   // a commit's mark
    static let id = NSUserInterfaceItemIdentifier("scm.commit")
    private let subject = NSTextField(labelWithString: ""), up = NSImageView(), down = NSImageView()
    private let graph = GraphView()
    /// The red "!" before the words of a breaking change ("feat!:").
    private let bang = NSTextField(labelWithString: "!"), mark = NSImageView()
    private let scope = NSTextField(labelWithString: ""), date = NSTextField(labelWithString: "")
    private let row = NSStackView()
    /// The commit's branches and tags, on a line of their own under its words, so the words keep the row's room.
    private let refsRow = NSStackView()
    private var badges: [NSView] = [], refs: [String]?, refsLane = 0
    private var graphWidth: NSLayoutConstraint?
    /// Counts the calls to `show`, so a landing or arrival timed for the commit shown before doesn't play on the next.
    private var shown = 0
    /// Called when the pointer came onto or left the row, so the commit's card follows it.
    var onHover: ((Bool) -> Void)?
    func setHover(_ on: Bool) { onHover?(on) }

    /// The height of the commit's line. A commit with a branch or tag has them on a second line under it.
    static var lineHeight: CGFloat { TextSize.of(Metrics.row) }
    static func height(_ refs: [String], remotes: Set<String>) -> CGFloat {
        labels(refs, remotes: remotes).isEmpty ? lineHeight : TextSize.of(Metrics.rowTwoLine)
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
        // A commit a pull would bring gets the arrow the other way.
        down.image = .symbol("arrow.down", String(localized: "Not pulled yet"))
        down.symbolConfiguration = .chrome(Metrics.iconTiny)
        down.contentTintColor = .textBlue
        for view in [mark, bang, subject, NSView(), scope, up, down, date] { row.addArrangedSubview(view) }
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
    /// reached the remote (`landsAfter`) starts as it was and lands after that many seconds. A commit a pull would
    /// bring is blue with an arrow down, and another branch's is grey, so the branch checked out reads first.
    /// `remotes` are the remote branches, whose labels get a cloud.
    func show(
        _ commit: GraphCommit, graphWidth width: CGFloat, isHead: Bool, pushed: Bool?, landsAfter delay: Double? = nil,
        arrivesAfter arrival: Double? = nil, place: CommitPlace = .branch, remotes: Set<String> = []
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
        let pull = Self.pullWords(place)
        subject.textColor = pull != nil ? .textBlue : place == .elsewhere ? .secondaryLabelColor : .labelColor
        down.isHidden = pull == nil
        down.toolTip = pull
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
        showBadges(commit.refs, remotes: remotes, lane: commit.lane)
        // The card (CommitCard) shows all this to the pointer, and VoiceOver reads it here.
        let when = Date(timeIntervalSince1970: commit.date).formatted(date: .abbreviated, time: .shortened)
        setAccessibilityHelp(
            "\(commit.subject)\n\n\(commit.author) · \(when)\n\(commit.hash.prefix(10))"
                + (commit.refs.isEmpty ? "" : "\n" + commit.refs.joined(separator: ", "))
                + (unpushed ? "\n" + String(localized: "Not pushed yet") : "") + (pull.map { "\n" + $0 } ?? ""))
    }

    /// What a commit a pull would bring says: "On origin, not pulled yet". Nil for any other.
    static func pullWords(_ place: CommitPlace) -> String? {
        guard case .incoming(let remote) = place else { return nil }
        return String(localized: "On \(remote), not pulled yet")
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
    private func showBadges(_ refs: [String], remotes: Set<String>, lane: Int) {
        if refs != self.refs || lane != refsLane {
            self.refs = refs
            refsLane = lane
            badges.forEach { $0.removeFromSuperview() }
            badges = Self.badges(refs, remotes: remotes, lane: lane)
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
    static func badges(_ refs: [String], remotes: Set<String>, lane: Int) -> [NSView] {
        let out = labels(refs, remotes: remotes)
        var views: [NSView] = out.prefix(1).map {
            let badge = Badge($0, lane: lane)
            // On its own line the name has the row's width; only a name longer than that ends in "…".
            badge.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return badge
        }
        if out.count > 1 {
            let more = Badge(RefLabel(text: "+\(out.count - 1)", kind: .more), lane: lane)
            more.toolTip = out.dropFirst().map(\.text).joined(separator: "\n")
            views.append(more)
        }
        return views
    }

    /// Local branches and tags (HEAD's branch first), and the remote branches `remotes` names, with a cloud before
    /// them. A branch with a slash is told by that list, not by the slash, which drew "wfix5/all" as a remote's. A
    /// remote ref shows only when there is no local branch of that name; its cloud tells it from a local "main".
    static func labels(_ refs: [String], remotes: Set<String>) -> [RefLabel] {
        var out: [RefLabel] = []
        let locals = Set(
            refs.compactMap { r -> String? in
                if r.hasPrefix("HEAD -> ") { return String(r.dropFirst(8)) }
                return r.hasPrefix("tag: ") || remotes.contains(r) || r == "HEAD" ? nil : r
            })
        for ref in refs where !ref.hasSuffix("/HEAD") {   // origin/HEAD only repeats origin/main
            if ref.hasPrefix("HEAD -> ") {
                out.insert(RefLabel(text: String(ref.dropFirst(8)), strong: true), at: 0)
            } else if ref == "HEAD" {
                out.insert(RefLabel(text: "HEAD", strong: true), at: 0)
            } else if ref.hasPrefix("tag: ") {
                out.append(RefLabel(text: String(ref.dropFirst(5)), kind: .tag))
            } else if remotes.contains(ref) {
                if !locals.contains(String(ref.drop { $0 != "/" }.dropFirst())) {
                    out.append(RefLabel(text: ref, kind: .remote))
                }
            } else {
                out.append(RefLabel(text: ref))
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
    /// The lanes' colours at a strength text can be read in (4.5:1 on the panel, in both appearances), for the names of
    /// the branches and tags on a lane's commits. The system colours are made for lines and dots.
    static let textColors: [NSColor] = [
        .textBlue, .textPurple, .textOrange,
        .dynamic(light: NSColor(hex: 0x00707D), dark: .systemTeal),
        .dynamic(light: NSColor(hex: 0xC2185B), dark: NSColor(hex: 0xFF6FA8)),
        .textGreen,
        .dynamic(light: NSColor(hex: 0x4B3FC4), dark: NSColor(hex: 0x9D97FF)),
        .dynamic(light: NSColor(hex: 0x7A5230), dark: NSColor(hex: 0xC9A27E))
    ]
    static func textColor(_ lane: Int) -> NSColor { textColors[lane % textColors.count] }

    var commit: GraphCommit?
    var isHead = false
    /// Under an expanded commit, only these lanes are drawn, straight down.
    var through: [Int]?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if let through {
            for lane in through { segment([lane, lane], from: 0, to: bounds.height, color: Self.color(lane)) }
            return
        }
        guard let commit else { return }
        let mid = min(bounds.height, CommitCell.lineHeight) / 2   // on the commit's words, above its branch line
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

    /// A line from `lanes[0]` at `y0` to `lanes[1]` at `y1`: straight down in one lane, curving between two.
    private func segment(_ lanes: [Int], from y0: CGFloat, to y1: CGFloat, color: NSColor) {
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
}
