import AppKit
import DesignKit

/// The line under a tab's title, as the sidebar draws one under a chat's name.
extension TabButton {
    /// Draws the line under the title as wide as its words: solid in the title's colour on the tab you type in (faint
    /// while the window is behind another), dotted in grey under another pane's front tab. Coming to the tab you type
    /// in, the line draws in from the left; leaving it, it runs out to the right first.
    func showLine(_ next: Line) {
        let was = lineShown
        lineShown = next
        placeLine()
        guard was != next, window != nil, !Motion.reduced else { return }
        if next == .solid {
            line.removeAnimation(forKey: "run")
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = Motion.appear
            draw.beginTime = CACurrentMediaTime() + Motion.drawInAfter
            draw.fillMode = .backwards
            draw.timingFunction = Motion.soft
            line.add(draw, forKey: "draw")
        } else if was == .solid {
            // The new look (dotted, or none) shows at once under a copy of the solid line that runs out.
            line.removeAnimation(forKey: "draw")
            let ghost = CAShapeLayer()
            ghost.path = line.path
            ghost.frame = line.frame
            ghost.fillColor = nil
            ghost.lineWidth = line.lineWidth
            ghost.strokeColor = solidColor.cgColor
            line.superlayer?.addSublayer(ghost)
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                MainActor.assumeIsolated { ghost.removeFromSuperlayer() }   // Core Animation runs it on the main thread
            }
            let out = CABasicAnimation(keyPath: "strokeStart")
            out.fromValue = 0
            out.toValue = 1
            out.duration = Motion.runOut
            out.timingFunction = CAMediaTimingFunction(name: .easeIn)
            out.fillMode = .forwards
            out.isRemovedOnCompletion = false
            ghost.add(out, forKey: "run")
            CATransaction.commit()
        }
    }

    private var solidColor: NSColor {
        (window?.looksActive ?? true) ? title.textColor ?? .labelColor : NSColor.labelColor.ink(.faint)
    }

    /// Puts the line under the title's words where they are now.
    func placeLine() {
        guard let row = content else { return }
        let frame = title.convert(title.bounds, to: row)
        let words = min(title.attributedStringValue.size().width, frame.width)
        let y = frame.minY + title.lastBaselineOffsetFromBottom + (title.font?.descender ?? -3) - 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: frame.minX + 2, y: y))
        path.addLine(to: CGPoint(x: frame.minX + 2 + max(0, words - 4), y: y))
        let color = lineShown == .solid ? solidColor : NSColor.labelColor.ink(.other)
        CATransaction.still {
            line.isHidden = lineShown == .none
            line.frame = row.bounds
            line.path = path
            effectiveAppearance.performAsCurrentDrawingAppearance { line.strokeColor = color.cgColor }
            let dot = SidebarCell.underlineWidth
            line.lineDashPattern = lineShown == .dotted ? [dot, dot] as [NSNumber] : nil
        }
    }
}

/// A tab's title, as wide as its words in the heaviest weight a title takes (a finished agent's, unread), so the tab
/// keeps its width, and the tabs after it their places, when its title turns medium or semibold.
final class TabTitle: NSTextField {
    static var widest: NSFont { .ui(TextSize.row, weight: .semibold) }
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        guard let heavy = cell?.copy() as? NSCell else { return size }
        heavy.font = Self.widest
        size.width = max(size.width, ceil(heavy.cellSize.width))
        return size
    }
    /// Called each time the words are laid out, for what lies under them (the tab's line).
    var laidOut: (@MainActor () -> Void)?
    /// The working light, and the line under the words, fit them again each time they're laid out: the tab's own
    /// layout comes first, while the title still has its old width (none, the first time).
    override func layout() {
        super.layout()
        refitShimmer()
        laidOut?()
    }
}
