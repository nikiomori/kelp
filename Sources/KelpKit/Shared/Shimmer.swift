import AppKit
import DesignKit

extension NSTextField {
    /// Lays a mask over the text that leaves it at `InkShade.shimmer` but for a band of full ink, which crosses it
    /// every `period`: a name whose agent works, in the sidebar and on its tab. Under Reduce Motion the band stands
    /// still. Off, it takes away only its own mask, so a name being written in (`SidebarCell.writeIn`) keeps its.
    func shimmer(_ on: Bool, every period: TimeInterval = Motion.shimmer) {
        guard on else {
            if layer?.mask is CAGradientLayer { layer?.mask = nil }
            return
        }
        wantsLayer = true
        guard let layer else { return }
        let mask = layer.mask as? CAGradientLayer ?? CAGradientLayer()
        mask.frame = layer.bounds
        if layer.mask !== mask {
            let rest = NSColor.black.ink(.shimmer).cgColor
            mask.colors = [rest, NSColor.black.cgColor, rest]
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.locations = [0.2, 0.38, 0.56]
            layer.mask = mask
        }
        guard !Motion.reduced, mask.animation(forKey: "shimmer")?.duration != period else { return }
        let pass = CABasicAnimation(keyPath: "locations")
        pass.fromValue = [-0.53, -0.35, -0.17]
        pass.toValue = [1.17, 1.35, 1.53]
        pass.duration = period
        pass.repeatCount = .infinity
        pass.beginTime = Motion.beat(period)   // so every working name's light crosses in step
        mask.add(pass, forKey: "shimmer")
    }
}
