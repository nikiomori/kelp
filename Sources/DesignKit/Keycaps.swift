import AppKit

/// The keys a palette knows, shown under its list with each key on a small cap: "↩ Run    ⌫ Everything". It is given
/// as one line, with segments four spaces apart and the key before the first space of each, so a translation keeps the
/// shape.
@MainActor
public final class Keycaps: NSStackView {
    public var stringValue = "" { didSet { if stringValue != oldValue { rebuild() } } }

    private func rebuild() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        spacing = Metrics.inset
        for segment in stringValue.components(separatedBy: "    ") where !segment.isEmpty {
            let parts = segment.split(separator: " ", maxSplits: 1).map(String.init)
            let cap = NSTextField(labelWithString: parts[0])
            cap.font = .ui(TextSize.micro, weight: .medium)
            cap.textColor = .secondaryLabelColor
            cap.alignment = .center
            let capBox = FillStack(views: [cap])   // its fill follows light / dark
            // In from the cap's edge as a count is from its capsule's.
            capBox.edgeInsets = NSEdgeInsets(
                top: Metrics.lineGap, left: Metrics.gapTight, bottom: Metrics.lineGap, right: Metrics.gapTight)
            capBox.fill = .fillSelected
            capBox.layer?.cornerRadius = Metrics.radiusXS
            let word = NSTextField(labelWithString: parts.count > 1 ? parts[1] : "")
            word.font = .ui(TextSize.caption)
            word.textColor = .secondaryLabelColor
            let pair = NSStackView(views: [capBox, word])
            pair.spacing = Metrics.gap
            addArrangedSubview(pair)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(stringValue)
    }
}
