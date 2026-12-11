// A chat's new state written into its name. When a working chat stops to ask, fails, or finishes with news, a pen
// crosses the name from the left: the new ink is behind it and the old ink runs out ahead of it, the stroke the line
// under the name draws in with.
import AppKit
import Core
import DesignKit

extension SidebarCell {
    /// The name as it is, to write the new ink over (`writeIn`), and how wide its words run. Nil when there is nothing
    /// to write: the chat wasn't working, its new state earns no mark, the row isn't on screen, or Reduce Motion is on.
    func nameBeforeWriting(_ next: Session) -> (picture: NSImage, width: CGFloat)? {
        guard shimmering, Self.corner(next) != nil, window != nil, !Motion.reduced, !title.bounds.isEmpty,
            let rep = title.bitmapImageRepForCachingDisplay(in: title.bounds)
        else { return nil }
        title.cacheDisplay(in: title.bounds, to: rep)
        let picture = NSImage(size: title.bounds.size)
        picture.addRepresentation(rep)
        return (picture, title.attributedStringValue.size().width)
    }

    /// Writes the name's new ink over `old` (`nameBeforeWriting`) in `Motion.appear`: the new words show behind the
    /// pen, the old ones (at the working name's rest) are wiped ahead of it, and the pen fades at the end.
    func writeIn(over old: (picture: NSImage, width: CGFloat)) {
        wantsLayer = true
        title.wantsLayer = true
        guard let layer, let label = title.layer else { return }
        // The name narrows when a time comes in at the row's end, so the old picture keeps its own size.
        let size = title.bounds.size, was = old.picture.size
        let run = min(
            max(size.width, was.width), max(old.width, title.attributedStringValue.size().width) + Metrics.lineGap)
        let ghost = CALayer(), wipe = CALayer(), reveal = CALayer(), pen = CALayer()
        CATransaction.still {
            writing.frame = title.convert(title.bounds, to: self)
            writing.sublayers = [ghost, pen]
            layer.addSublayer(writing)
            ghost.frame = CGRect(origin: .zero, size: was)
            ghost.contents = old.picture
            ghost.contentsScale = window?.backingScaleFactor ?? 2
            ghost.opacity = Float(InkShade.shimmer.rawValue)
            // The old words show right of the pen: a mask pinned to the name's right edge that narrows.
            wipe.backgroundColor = NSColor.black.cgColor
            wipe.anchorPoint = CGPoint(x: 1, y: 0.5)
            wipe.frame = CGRect(x: run, y: 0, width: max(0, was.width - run), height: was.height)
            ghost.mask = wipe
            // The new words show left of it: a mask pinned to the left edge that widens to the whole name.
            reveal.backgroundColor = NSColor.black.cgColor
            reveal.anchorPoint = CGPoint(x: 0, y: 0.5)
            reveal.frame = label.bounds
            label.mask = reveal
            pen.backgroundColor = ink(.full).cgColor
            pen.shadowColor = ink(.full).cgColor
            pen.shadowOpacity = 1
            pen.shadowRadius = Metrics.gapTight
            pen.shadowOffset = .zero
            pen.bounds = CGRect(x: 0, y: 0, width: Self.underlineWidth, height: size.height)
            pen.position = CGPoint(x: run, y: size.height / 2)
            pen.opacity = 0
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs the completion on the main thread
                guard let self else { return }
                if self.title.layer?.mask === reveal { self.title.layer?.mask = nil }
                if ghost.superlayer === self.writing { self.writing.removeFromSuperlayer() }
            }
        }
        wipe.add(stroke("bounds.size.width", from: was.width, to: max(0, was.width - run)), forKey: "write")
        reveal.add(stroke("bounds.size.width", from: 0, to: run), forKey: "write")
        pen.add(stroke("position.x", from: 0, to: run), forKey: "write")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, NSNumber(value: Motion.appear / (Motion.appear + Motion.fast)), 1]
        fade.duration = Motion.appear + Motion.fast
        pen.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func stroke(_ path: String, from start: CGFloat, to end: CGFloat) -> CABasicAnimation {
        let move = CABasicAnimation(keyPath: path)
        move.fromValue = start
        move.toValue = end
        move.duration = Motion.appear
        move.timingFunction = Motion.soft
        return move
    }
}
