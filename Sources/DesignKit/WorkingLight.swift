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
            content.mask {
                TimelineView(.animation) { _ in
                    let at = (CACurrentMediaTime() - Motion.beat(Motion.shimmer)) / Motion.shimmer * 1.7 - 0.35
                    let ink = InkShade.working(dark: scheme == .dark)
                    let rest = Color.black.opacity(ink.rest), light = Color.black.opacity(ink.light)
                    LinearGradient(
                        colors: [rest, light, rest], startPoint: UnitPoint(x: at - 0.18, y: 0.5),
                        endPoint: UnitPoint(x: at + 0.18, y: 0.5))
                }
            }
        }
    }
}
