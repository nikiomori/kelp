import AppKit
import DesignKit
import SwiftUI

/// The bar's stripes while a clean runs: a pen moves back along them and leaves them empty, as far as the clean is,
/// and the light of working things crosses what is left. Under Reduce Motion the stripes only get shorter.
struct EmptyingStripes: View, Animatable {
    private static let light: CGFloat = 26   // the width of the light that crosses them
    private static let over: CGFloat = 2   // how far the pen stands out of the bar, above and below
    let width: CGFloat
    /// How much of them the pen has emptied, from 0 to 1. Everything here is drawn from it, so nothing lags the pen.
    var drawn: Double
    @State private var writing = false
    @Environment(\.colorScheme) private var scheme
    nonisolated var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    /// How the pen moves to where the clean is now, in `step` or no quicker than it can be followed.
    static func pen(_ step: TimeInterval) -> Animation? {
        Motion.reduced ? nil : .smooth(duration: max(Motion.appear, step))
    }

    var body: some View {
        let left = width * (1 - drawn)
        DiskFill(group: .leftAlone)
            .overlay(alignment: .leading) {
                DiskFill(group: .rebuilds)
                    .overlay { if !Motion.reduced { crossing(left) } }
                    .mask(alignment: .leading) { Rectangle().frame(width: left) }
            }
            .frame(width: width).clipShape(Capsule())
            .overlay(alignment: .leading) {
                if !Motion.reduced {
                    Capsule().fill(Color(nsColor: .themeAccent)).frame(width: Metrics.underline)
                        .padding(.vertical, -Self.over)
                        .shadow(color: Color(nsColor: .themeAccent), radius: Metrics.gapTight)
                        .opacity(writing ? min(1, left / Metrics.gapTight) : 0)   // it fades as it arrives
                        .animation(.easeOut(duration: Motion.fast), value: writing)
                        .offset(x: left - Metrics.underline / 2)
                }
            }
            .onAppear { writing = true }
    }

    private var shine: Color { Color(nsColor: .white.ink(scheme == .dark ? .other : .line)) }

    private func crossing(_ left: CGFloat) -> some View {
        TimelineView(.animation) { _ in
            let phase = (CACurrentMediaTime() - Motion.beat(Motion.shimmer)) / Motion.shimmer
            LinearGradient(colors: [.clear, shine, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.light)
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(x: -Self.light + (left + Self.light) * phase)
        }
    }
}
