import AppKit
import SwiftUI

extension View {
    /// The light that crosses words while their work goes on, as `NSTextField.shimmer` lays it over a working chat's
    /// name.
    public func workingLight() -> some View { modifier(WorkingLight()) }
}

private struct WorkingLight: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if Motion.reduced {
            content.opacity(InkShade.shimmer.rawValue)
        } else {
            content.mask { CrossingLight(dark: scheme == .dark) }
        }
    }
}

/// How much shows of the words under it. Core Animation moves the light: for each frame of one that SwiftUI moves, it
/// lays out the whole page the words are on, which took a chat a fifth of the main thread for as long as its agent
/// worked.
private struct CrossingLight: NSViewRepresentable {
    let dark: Bool
    func makeNSView(context: Context) -> CrossingLightView { CrossingLightView() }
    func updateNSView(_ view: CrossingLightView, context: Context) { view.show(dark: dark) }
}

final class CrossingLightView: NSView {
    let light = CAGradientLayer()
    /// How far the light reaches each side of its middle, and where that starts and ends, in widths of the words.
    private static let reach = 0.18, way = (from: -0.35, to: 1.35)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(light)
        // A picture of the window is made without what moves: the words are at rest there.
        light.startPoint = CGPoint(x: Self.way.from - Self.reach, y: 0.5)
        light.endPoint = CGPoint(x: Self.way.from + Self.reach, y: 0.5)
        let ends = [("startPoint", light.startPoint), ("endPoint", light.endPoint)].map { end, from in
            let move = CABasicAnimation(keyPath: end)
            move.fromValue = from
            move.toValue = CGPoint(x: from.x + Self.way.to - Self.way.from, y: 0.5)
            return move
        }
        let cross = CAAnimationGroup()
        cross.animations = ends
        cross.duration = Motion.shimmer
        cross.repeatCount = .infinity
        cross.beginTime = Motion.beat(Motion.shimmer)
        cross.isRemovedOnCompletion = false   // else it is gone once the words were out of the window
        light.add(cross, forKey: "cross")
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(dark: Bool) {
        let ink = InkShade.working(dark: dark)
        CATransaction.still {
            light.colors = [ink.rest, ink.light, ink.rest].map { NSColor.black.withAlphaComponent($0).cgColor }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.still { light.frame = bounds }
    }
}
