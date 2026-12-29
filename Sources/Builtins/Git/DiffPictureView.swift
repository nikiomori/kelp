import AppKit
import DesignKit
import KelpKit

/// A changed picture in the diff: the old one and the new one side by side, or in the one-column layout one over the
/// other with a divider to drag. A new or a deleted picture stands alone.
final class DiffPictureView: NSView {
    struct Content: Equatable {
        var path = "", old = PictureSide.none, new = PictureSide.none, sideBySide = true, split: CGFloat = 0.5
    }
    var content = Content() {
        didSet {
            guard content != oldValue else { return }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            describe()
        }
    }
    /// Called as the divider moves, with its new place.
    var onSplit: ((CGFloat) -> Void)?
    /// Called for a click on pictures with a divider, so the arrow keys move it.
    var onPick: (() -> Void)?
    /// What one press of an arrow key moves the divider by.
    static let step: CGFloat = 0.02

    override var isFlipped: Bool { true }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    private var plan: PicturePlan {
        PicturePlan(old: content.old, new: content.new, sideBySide: content.sideBySide, width: bounds.width)
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        let plan = plan
        if plan.overlaid, let rect = plan.new { return drawOverlaid(rect, plan) }
        let alone = content.old == .none || content.new == .none, half = bounds.width / 2
        if let rect = plan.old {
            let name = alone ? String(localized: "Deleted") : String(localized: "Before")
            draw(content.old, name, rect, NSRect(x: 0, y: 0, width: alone ? bounds.width : half, height: 0))
        }
        if let rect = plan.new {
            let name = alone ? newWord : String(localized: "After")
            draw(
                content.new, name, rect,
                NSRect(x: alone ? 0 : half, y: 0, width: alone ? bounds.width : half, height: 0))
        }
        guard !alone else { return }
        NSColor.separatorColor.setFill()
        NSRect(
            x: half, y: Metrics.gap, width: Metrics.hairline, height: bounds.height - 2 * Metrics.gap
        ).fill()
    }

    private var newWord: String { String(localized: "New (picture)", defaultValue: "New") }

    /// One side: its name and facts over it, and the picture, or the words that stand for it, in `rect`.
    private func draw(_ side: PictureSide, _ name: String, _ rect: NSRect, _ column: NSRect) {
        let title = Self.title(name, side.picture?.facts, .center)
        title.draw(
            in: NSRect(x: column.minX, y: PicturePlan.top, width: column.width, height: PicturePlan.line))
        switch side {
        case .none, .waiting, .file: break
        case .picture(let picture): paint(picture, rect)
        case .missing(let why):
            let words = NSAttributedString(
                string: why,
                attributes: [
                    .font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: Self.paragraph(.center)
                ])
            let tall = words.boundingRect(with: rect.size, options: .usesLineFragmentOrigin).height
            words.draw(in: NSRect(x: rect.minX, y: rect.midY - tall / 2, width: rect.width, height: tall))
        }
    }

    private func paint(_ picture: DiffPicture, _ rect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        picture.image?.draw(
            in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawOverlaid(_ rect: NSRect, _ plan: PicturePlan) {
        guard let old = content.old.picture, let new = content.new.picture else { return }
        let x = (rect.minX + rect.width * content.split).rounded()
        for (picture, part) in [
            (old, NSRect(x: rect.minX, y: rect.minY, width: x - rect.minX, height: rect.height)),
            (new, NSRect(x: x, y: rect.minY, width: rect.maxX - x, height: rect.height))
        ] {
            NSGraphicsContext.saveGraphicsState()
            part.clip()
            paint(picture, rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        drawNames(old, new, rect, plan)
        // White with a grey rim in either appearance, because it lies on a picture of any colour.
        let bar = NSRect(
            x: x - Metrics.strokeBold / 2, y: rect.minY - Metrics.gap, width: Metrics.strokeBold,
            height: rect.height + 2 * Metrics.gap)
        let knob = NSRect(
            x: x - Metrics.control / 2, y: rect.midY - Metrics.control / 2, width: Metrics.control,
            height: Metrics.control)
        for shape in [NSBezierPath(rect: bar), NSBezierPath(ovalIn: knob)] {
            NSColor.gray.setStroke()
            shape.lineWidth = Metrics.strokeBold
            shape.stroke()
            NSColor.white.setFill()
            shape.fill()
        }
        guard
            let arrows = NSImage.symbol("chevron.left.chevron.right").withSymbolConfiguration(
                .chrome(Metrics.iconTiny).applying(.init(paletteColors: [.black])))
        else { return }
        arrows.draw(
            in: NSRect(
                x: knob.midX - arrows.size.width / 2, y: knob.midY - arrows.size.height / 2,
                width: arrows.size.width, height: arrows.size.height))
    }

    /// "Before" at the picture's left and "After" at its right, or over its two ends when it takes the whole width.
    private func drawNames(_ old: DiffPicture, _ new: DiffPicture, _ rect: NSRect, _ plan: PicturePlan) {
        let before = String(localized: "Before"), after = String(localized: "After")
        if plan.namesBeside {
            let gap = Metrics.inset, tall = 2 * PicturePlan.line
            Self.title(before, old.facts, .right, stacked: true)
                .draw(in: NSRect(x: 0, y: rect.minY, width: rect.minX - gap, height: tall))
            Self.title(after, new.facts, .left, stacked: true)
                .draw(in: NSRect(x: rect.maxX + gap, y: rect.minY, width: bounds.maxX - rect.maxX - gap, height: tall))
        } else {
            let half = bounds.width / 2 - Metrics.pageInset
            Self.title(before, old.facts, .left)
                .draw(in: NSRect(x: Metrics.pageInset, y: PicturePlan.top, width: half, height: PicturePlan.line))
            Self.title(after, new.facts, .right)
                .draw(in: NSRect(x: bounds.midX, y: PicturePlan.top, width: half, height: PicturePlan.line))
        }
    }

    private static func paragraph(_ align: NSTextAlignment) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        return style
    }
    private static func title(
        _ name: String, _ facts: String?, _ align: NSTextAlignment, stacked: Bool = false
    ) -> NSAttributedString {
        let style = paragraph(align)
        let text = NSMutableAttributedString(
            string: name,
            attributes: [
                .font: NSFont.ui(TextSize.caption, weight: .medium), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style
            ])
        guard let facts else { return text }
        text.append(
            NSAttributedString(
                string: (stacked ? "\n" : "  ") + facts,
                attributes: [
                    .font: NSFont.uiDigits(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: style
                ]))
        return text
    }

    // MARK: the divider

    override func resetCursorRects() {
        let plan = plan
        if plan.overlaid, let rect = plan.new { addCursorRect(rect, cursor: .resizeLeftRight) }
    }
    override func mouseDown(with event: NSEvent) {
        guard plan.overlaid else { return super.mouseDown(with: event) }
        onPick?()
        drag(to: event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard plan.overlaid else { return super.mouseDragged(with: event) }
        drag(to: event)
    }
    private func drag(to event: NSEvent) {
        guard let rect = plan.new, rect.width > 0 else { return }
        move(to: (convert(event.locationInWindow, from: nil).x - rect.minX) / rect.width)
    }
    /// Moves the divider by `steps` presses of an arrow key. Returns false when there is no divider.
    @discardableResult func nudge(_ steps: Int) -> Bool {
        guard plan.overlaid else { return false }
        move(to: content.split + CGFloat(steps) * Self.step)
        return true
    }
    private func move(to split: CGFloat) {
        content.split = min(1, max(0, split))
        onSplit?(content.split)
    }

    // MARK: VoiceOver

    /// The pictures are one element that says what is on each side, and with a divider, a slider that moves it.
    private func describe() {
        func words(_ name: String, _ side: PictureSide) -> String? {
            switch side {
            case .none, .file: nil
            case .waiting: name
            case .picture(let picture): name + " " + picture.facts
            case .missing(let why): why
            }
        }
        let alone = content.old == .none || content.new == .none
        let parts = [
            words(alone ? String(localized: "Deleted") : String(localized: "Before"), content.old),
            words(alone ? newWord : String(localized: "After"), content.new)
        ]
        setAccessibilityElement(true)
        setAccessibilityLabel(([content.path] + parts.compactMap { $0 }).joined(separator: ", "))
        setAccessibilityRole(plan.overlaid ? .slider : .image)
        setAccessibilityValue(plan.overlaid ? Int((content.split * 100).rounded()) : nil)
    }
    override func accessibilityPerformIncrement() -> Bool { nudge(1) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-1) }
}
