import AppKit
import DesignKit

/// A pane filling the editor area moves there (a "move" in the motion rules: the same thing, a new place). Going in,
/// the pane grows out of its place while a picture of the panes before fades under it; coming back, a picture of it
/// shrinks into its place over the panes that are back. The views themselves change shape once, at the start, so a
/// terminal is resized once. Under Reduce Motion, off screen or with no picture, the area just changes.
extension EditorArea {
    struct ZoomMove {
        let pane: String
        let growing: Bool
        /// The area before it changes shape, from the window server (a terminal's Metal and web content are in it).
        let picture: CGImage
        /// Where the pane stood before, in the area.
        let place: NSRect
    }

    /// The pane that shows alone: the one zoomed, or beside a web page the one in use (`Workbench.hasOnePane`).
    var alone: String? {
        guard (layout.root?.sessions.count ?? 0) > 1 else { return nil }
        if let zoomed { return zoomed }
        guard app.workbench.hasOnePane(workspaceId) else { return nil }
        return staying.flatMap(layout.group(of:)) ?? layout.focusedGroup?.id
    }

    /// ⇧⌘↩ or a pane's zoom button: that pane (for the key, the focused one) takes the focus and fills the editor
    /// area, growing out of its place, or every pane comes back (like zooming a split in Terminal or Ghostty).
    func toggleZoom(_ gid: String? = nil) {
        guard let group = gid.flatMap({ layout.groups[$0] }) ?? layout.focusedGroup,
            (layout.root?.sessions.count ?? 0) > 1
        else {
            NSSound.beep()
            return
        }
        let growing = alone == nil
        layout.focused = group.id
        let move = zoomMove(of: group.id, growing: growing)
        if app.workbench.isTight(workspaceId) {   // one pane is the start there, and all of them are asked for
            (layout.allBesidePage, zoomed) = (growing ? nil : true, nil)
        } else {
            zoomed = growing ? group.id : nil
        }
        render()
        move.map(run)
        focusSelected()
    }

    /// The name of the picture a move lays in the area.
    static let zoomPicture = "kelp.zoom"

    /// Taken before the area changes shape.
    func zoomMove(of gid: String, growing: Bool) -> ZoomMove? {
        guard let group = groupViews[gid], group.window != nil, let picture = view.pictureForSwitch() else {
            return nil
        }
        return ZoomMove(pane: gid, growing: growing, picture: picture, place: view.convert(group.bounds, from: group))
    }

    /// Runs once the area has its new shape.
    func run(_ move: ZoomMove) {
        guard let group = groupViews[move.pane] else { return }
        view.layoutSubtreeIfNeeded()
        view.wantsLayer = true
        group.wantsLayer = true
        guard let host = view.layer, let pane = group.layer, let superview = group.superview else { return }
        let picture = CALayer()
        picture.name = Self.zoomPicture
        picture.contents = move.picture
        picture.contentsGravity = .resize
        picture.contentsScale = view.window?.backingScaleFactor ?? 2
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        let change = CABasicAnimation(keyPath: "transform"), moved: CALayer
        change.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        if move.growing {
            // The pane, already full size, is drawn at its old place and grows; the old panes fade under it.
            picture.frame = host.bounds
            picture.zPosition = -1
            fade.values = [1, 0]
            change.fromValue = NSValue(
                caTransform3D: Self.transform(
                    showing: group.frame, at: superview.convert(move.place, from: view), anchor: pane.anchorPoint))
            moved = pane
        } else {
            // A picture of the full pane shrinks into its place, and goes once it's there.
            let place = view.convert(group.bounds, from: group)
            picture.frame = place
            picture.zPosition = 1
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.7, 1]
            change.fromValue = NSValue(
                caTransform3D: Self.transform(showing: place, at: host.bounds, anchor: picture.anchorPoint))
            moved = picture
        }
        CATransaction.still {
            CATransaction.setCompletionBlock {
                MainActor.assumeIsolated { picture.removeFromSuperlayer() }   // Core Animation runs it on the main thread
            }
            picture.opacity = 0   // where it ends, so nothing shows it again before it goes
            host.insertSublayer(picture, at: 0)
            picture.add(Self.timed(fade), forKey: "opacity")
            moved.add(Self.timed(change), forKey: Self.zoomPicture)
        }
    }

    /// The transform that draws a layer standing at `frame` (anchored at `anchor`, a fraction of its size) at `place`.
    nonisolated static func transform(showing frame: CGRect, at place: CGRect, anchor: CGPoint) -> CATransform3D {
        let sx = place.width / frame.width, sy = place.height / frame.height
        let ax = frame.minX + anchor.x * frame.width, ay = frame.minY + anchor.y * frame.height
        // A point p is drawn at a + s(p - a) + t: t takes the frame's corner to the place's.
        let tx = place.minX - (ax + sx * (frame.minX - ax)), ty = place.minY - (ay + sy * (frame.minY - ay))
        return CATransform3DConcat(CATransform3DMakeScale(sx, sy, 1), CATransform3DMakeTranslation(tx, ty, 0))
    }

    private static func timed<T: CAPropertyAnimation>(_ animation: T) -> T {
        animation.duration = Motion.appear
        animation.timingFunction = Motion.soft
        return animation
    }
}
