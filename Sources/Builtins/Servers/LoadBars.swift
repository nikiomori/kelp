import AppKit
import DesignKit

/// A machine's readings in its heading's line: an upright bar each for CPU, memory and disk, always in that order,
/// filled from the foot as far as it is used and orange from 90 %. One that isn't read yet is an empty bar, so the
/// others keep their places. The heading's tooltip and label say the numbers.
final class LoadBars: NSView {
    /// How full each is, from 0 to 1, or nil while it isn't read.
    var shares: [Double?] = [nil, nil, nil] { didSet { if shares != oldValue { needsDisplay = true } } }
    /// The list's ink, which the bars are drawn in.
    var ink = NSColor.labelColor { didSet { if ink != oldValue { needsDisplay = true } } }
    private static let height = Metrics.mark

    override init(frame: NSRect) {
        super.init(frame: frame)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// As far apart as they are wide.
    override var intrinsicContentSize: NSSize {
        NSSize(width: Metrics.meterThin * CGFloat(2 * shares.count - 1), height: Self.height)
    }

    /// A bar's fill: as tall as its share, a hairline at the least, so a machine at rest still shows its reading.
    static func fill(_ share: Double, in bar: NSRect) -> NSRect {
        let tall = min(bar.height, max(Metrics.hairline, bar.height * share))
        return NSRect(x: bar.minX, y: bar.minY, width: bar.width, height: tall)
    }
    static func color(_ share: Double, ink: NSColor) -> NSColor {
        ServerReading.strained(share) ? .textOrange : ink.ink(.dim)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, share) in shares.enumerated() {
            let bar = NSRect(
                x: CGFloat(index * 2) * Metrics.meterThin, y: 0, width: Metrics.meterThin, height: bounds.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: bar, xRadius: bar.width / 2, yRadius: bar.width / 2).addClip()
            ink.ink(.guide).setFill()
            bar.fill()
            if let share {
                Self.color(share, ink: ink).setFill()
                Self.fill(share, in: bar).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
