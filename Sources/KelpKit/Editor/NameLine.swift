// The line under a tab's name, a chat's in its strip and a page's in the browser's list, as the sidebar draws one under
// a chat's name.
import AppKit
import DesignKit

package final class NameLine: CAShapeLayer {
    package enum Look { case none, solid, dotted }
    @MainActor package private(set) var look = Look.none

    /// Draws the line under `title` as wide as its words: solid in the title's colour on the tab you type in (faint
    /// while the window is behind another), dotted in grey under another one in sight. Coming to the tab you type in,
    /// the line draws in from the left; leaving it, it runs out to the right first.
    @MainActor package func show(_ next: Look, under title: NSTextField, in row: NSView) {
        let was = look
        look = next
        place(under: title, in: row)
        guard was != next, row.window != nil, !Motion.reduced else { return }
        if next == .solid {
            removeAnimation(forKey: "run")
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = Motion.appear
            draw.beginTime = CACurrentMediaTime() + Motion.drawInAfter
            draw.fillMode = .backwards
            draw.timingFunction = Motion.soft
            add(draw, forKey: "draw")
        } else if was == .solid {
            // The new look (dotted, or none) shows at once under a copy of the solid line that runs out.
            removeAnimation(forKey: "draw")
            let ghost = CAShapeLayer()
            ghost.path = path
            ghost.frame = frame
            ghost.fillColor = nil
            ghost.lineWidth = lineWidth
            row.effectiveAppearance.performAsCurrentDrawingAppearance {
                ghost.strokeColor = Self.solid(title).cgColor
            }
            superlayer?.addSublayer(ghost)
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

    @MainActor private static func solid(_ title: NSTextField) -> NSColor {
        (title.window?.looksActive ?? true) ? title.textColor ?? .labelColor : NSColor.labelColor.ink(.faint)
    }

    /// Puts the line under the title's words where they are now.
    @MainActor package func place(under title: NSTextField, in row: NSView) {
        let place = title.convert(title.bounds, to: row)
        let words = min(title.attributedStringValue.size().width, place.width - 4)   // the cell's inset, each side
        let y = place.minY + title.lastBaselineOffsetFromBottom + (title.font?.descender ?? -3) - 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: place.minX + 2, y: y))
        path.addLine(to: CGPoint(x: place.minX + 2 + max(0, words), y: y))
        CATransaction.still {
            isHidden = look == .none
            frame = row.bounds
            self.path = path
            fillColor = nil
            lineWidth = Metrics.underline
            row.effectiveAppearance.performAsCurrentDrawingAppearance {   // a faded colour is of where it's made
                strokeColor = (look == .solid ? Self.solid(title) : NSColor.labelColor.ink(.other)).cgColor
            }
            lineDashPattern = look == .dotted ? [Metrics.underline, Metrics.underline] as [NSNumber] : nil
        }
    }
}
