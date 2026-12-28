import SwiftUI

/// Parts of a whole side by side in a fixed order, with the free rest hatched, as Storage in System Settings draws a
/// disk. `end` is a part kept at the far end (room held back). The legend under it marks each part with `Swatch`. The
/// parts grow and shrink when they change.
public struct PartsBar: View {
    public struct Part: Identifiable, Equatable {
        public let id: String, value: Double, color: Color
        public init(id: String, value: Double, color: Color) {
            self.id = id
            self.value = value
            self.color = color
        }
    }
    public static let height: CGFloat = 8
    let parts: [Part], total: Double, end: Part?
    /// A bar under other words (the agent card's context): `Metrics.meter` thick, the free rest a plain track.
    let quiet: Bool

    public init(_ parts: [Part], total: Double, end: Part? = nil, quiet: Bool = false) {
        self.parts = parts
        self.total = total
        self.end = end
        self.quiet = quiet
    }

    public var body: some View {
        GeometryReader { geometry in
            // One point goes between parts.
            let room = geometry.size.width - CGFloat(parts.count + (end == nil ? 0 : 1))
            let width = { (part: Part) in max(1, room * (total > 0 ? min(1, part.value / total) : 0)) }
            HStack(spacing: 1) {
                ForEach(parts) { p in Rectangle().fill(p.color).frame(width: width(p)) }
                if quiet { Rectangle().fill(Color(nsColor: .fillRest)) } else { Hatch() }
                if let end { Rectangle().fill(end.color).frame(width: width(end)) }
            }
        }
        .frame(height: quiet ? Metrics.meter : Self.height)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusXS))
        .animation(.easeOut(duration: Motion.duration(Motion.base)), value: parts)
    }

    /// The free rest: thin diagonal lines over the resting fill.
    struct Hatch: View {
        var body: some View {
            Canvas { context, size in
                var path = Path(), x = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += Hatching.step
                }
                // The same lines `Hatching` draws in AppKit.
                context.stroke(path, with: .color(Color(nsColor: Hatching.color)), lineWidth: Metrics.hairline)
            }
            .background(Color(nsColor: .fillRest))
        }
    }

    /// A part's colour in the legend, a square as tall as the bar; nil stands for the free rest's hatching.
    public struct Swatch: View {
        let color: Color?
        public init(_ color: Color?) { self.color = color }
        public var body: some View {
            let shape = RoundedRectangle(cornerRadius: Metrics.radiusXS / 2)
            Group { if let color { shape.fill(color) } else { Hatch().clipShape(shape) } }
                .frame(width: PartsBar.height, height: PartsBar.height)
        }
    }
}

/// How full one thing is: a thin capsule track filled from the left in `tint`. When empty, it shows a dot as wide as
/// the bar is high. It is `Metrics.meter` thick, a point less in a popover.
public struct MeterBar: View {
    let share: Double, tint: Color, height: CGFloat
    /// How a reading of a limit is tinted (a plan's use, a disk, a machine's memory): grey, orange from 70 %, red from
    /// 90 %.
    public static func tint(_ share: Double) -> Color {
        share >= 0.9 ? .red : share >= 0.7 ? Color(nsColor: .needsYou) : .secondary
    }
    public init(share: Double, tint: Color = .secondary, height: CGFloat = Metrics.meter) {
        self.share = share
        self.tint = tint
        self.height = height
    }
    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint).frame(width: max(height, geometry.size.width * min(1, max(0, share))))
            }
        }
        .frame(height: height)
        .animation(Motion.reduced ? nil : .easeOut(duration: Motion.base), value: share)   // as PartsBar's parts move
    }
}
