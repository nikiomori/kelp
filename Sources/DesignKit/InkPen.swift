import AppKit

/// Writes a name's new ink over the old. A pen crosses the name from the left: the new ink is behind it and the old
/// ink runs out ahead of it, the stroke the line under a name draws in with. A sidebar chat's new state and the
/// Artifacts panel's pages of the chat in front come this way.
@MainActor
public final class InkPen {
    /// The name as it was: its picture, and how wide its words run.
    public struct Old {
        let picture: NSImage, width: CGFloat
    }
    /// The old words and the pen, over the name while it is written.
    public let layer = CALayer()
    public init() {}

    /// The name as it is now, to write over, without the light that crosses it: `write` fades the words to the light's
    /// rest, and a picture that had it already came out twice as faint. Nil when nothing would show of it: it isn't on
    /// screen, or Reduce Motion is on.
    public static func old(_ name: NSTextField) -> Old? {
        guard name.window != nil, !Motion.reduced, !name.bounds.isEmpty,
            let rep = name.bitmapImageRepForCachingDisplay(in: name.bounds)
        else { return nil }
        let light = name.layer?.mask
        CATransaction.still { name.layer?.mask = nil }
        name.cacheDisplay(in: name.bounds, to: rep)
        CATransaction.still { name.layer?.mask = light }
        let picture = NSImage(size: name.bounds.size)
        picture.addRepresentation(rep)
        return Old(picture: picture, width: name.attributedStringValue.size().width)
    }

    /// Writes the name's new ink over `old` in `Motion.appear`: the new words show behind the pen, the old ones (at
    /// `fade`) are wiped ahead of it, and the pen fades at the end. `view` holds the name and takes the layer. `then`
    /// runs once the pen has let go of the name's mask.
    public func write(
        _ name: NSTextField, over old: Old, in view: NSView, ink: NSColor, fade rest: Double = 1,
        then: (@MainActor () -> Void)? = nil
    ) {
        view.wantsLayer = true
        name.wantsLayer = true
        guard let host = view.layer, let label = name.layer else { return }
        // The name narrows when a time comes in at the row's end, so the old picture keeps its own size.
        let size = name.bounds.size, was = old.picture.size
        let run = min(
            max(size.width, was.width), max(old.width, name.attributedStringValue.size().width) + Metrics.lineGap)
        let ghost = CALayer(), wipe = CALayer(), reveal = CALayer(), pen = CALayer()
        CATransaction.still {
            layer.frame = name.convert(name.bounds, to: view)
            layer.sublayers = [ghost, pen]
            host.addSublayer(layer)
            ghost.frame = CGRect(origin: .zero, size: was)
            ghost.contents = old.picture
            ghost.contentsScale = view.window?.backingScaleFactor ?? 2
            ghost.opacity = Float(rest)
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
            pen.backgroundColor = ink.cgColor
            pen.shadowColor = ink.cgColor
            pen.shadowOpacity = 1
            pen.shadowRadius = Metrics.gapTight
            pen.shadowOffset = .zero
            pen.bounds = CGRect(x: 0, y: 0, width: Metrics.underline, height: size.height)
            pen.position = CGPoint(x: run, y: size.height / 2)
            pen.opacity = 0
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak name] in
            MainActor.assumeIsolated {   // Core Animation runs the completion on the main thread
                if name?.layer?.mask === reveal { name?.layer?.mask = nil }
                if let self, ghost.superlayer === self.layer { self.layer.removeFromSuperlayer() }
                then?()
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
