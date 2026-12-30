import AppKit
import DesignKit
import KelpKit

/// The lines over an agent's terminal: what of the user's the chat was let into (`ChatLine`).
@MainActor
final class ChatLines: NSView {
    private var lines: [ChatLine] = []
    private var bars: [String: Bar] = [:]
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        height.isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The terminal under the lines gets its new height at once, as each step of an animation would have the agent draw
    /// everything again. The lines themselves come in and fade out.
    func show(_ lines: [ChatLine]) {
        guard lines != self.lines else { return }
        let old = self.lines, oldBars = bars
        self.lines = lines
        bars = [:]
        for line in old where !lines.contains(line) { oldBars[line.id]?.leaveGhost(in: superview ?? self) }
        subviews.forEach { $0.removeFromSuperview() }
        var top = topAnchor, tall: CGFloat = 0
        for line in lines {
            let kept = old.contains(line) ? oldBars[line.id] : nil, bar = kept ?? Self.bar(line)
            bars[line.id] = bar
            bar.translatesAutoresizingMaskIntoConstraints = false
            addSubview(bar)
            NSLayoutConstraint.activate([
                bar.topAnchor.constraint(equalTo: top), bar.leadingAnchor.constraint(equalTo: leadingAnchor),
                bar.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            top = bar.bottomAnchor
            tall += bar.fittingSize.height
            if kept == nil { bar.comeIn() }
        }
        height.constant = tall
    }

    private static func bar(_ line: ChatLine) -> Bar {
        let icon = NSImageView(image: .symbol(line.symbol))
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = .secondaryLabelColor
        let words = NSMutableAttributedString(
            string: line.words,
            attributes: [
                .font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: NSParagraphStyle.truncatingTail
            ])
        words.addAttributes(
            [.font: NSFont.ui(TextSize.row, weight: .medium), .foregroundColor: NSColor.labelColor],
            range: (line.words as NSString).range(of: line.name))
        let open = PointerButton(title: "", action: line.onOpen)
        open.bare = true
        open.attributedTitle = words
        open.toolTip = line.tip
        open.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let end = PointerButton(title: line.end.title, action: line.onEnd)
        end.toolTip = line.end.tip
        end.padding = Metrics.gap
        end.restFill = .fillRest
        return Bar.content([icon, open], [end])
    }
}

extension PaneView {
    func buildLines() {
        addSubview(lines, positioned: .below, relativeTo: foot)   // in a low pane a card lies over them and the corner
        NSLayoutConstraint.activate([
            lines.topAnchor.constraint(equalTo: topAnchor), lines.leadingAnchor.constraint(equalTo: leadingAnchor),
            lines.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        guard !embedded else { return }
        let id = sessionId
        track(owner: self) { [app] in
            app.extensions.all.chatLines.flatMap { $0(id) }
        } changed: { [weak self] in
            self?.lines.show($0)
        }
    }
}
