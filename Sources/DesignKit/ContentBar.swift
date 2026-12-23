import SwiftUI

/// `Bar.content` in SwiftUI: a tab's toolbar, 32 pt (scaled with the text size), with small controls, a little room
/// between them, and a flexible space where the content puts a `Spacer`.
/// A page gives its name `.layoutPriority(1)`, so the grey facts beside it give way first.
public struct ContentBar<Content: View>: View {
    private let content: Content, inset: CGFloat
    /// `inset` is the page's own (`Metrics.pageInset`) where the bar's name stands over the page's titles.
    public init(inset: CGFloat = Metrics.inset, @ViewBuilder _ content: () -> Content) {
        (self.inset, self.content) = (inset, content())
    }

    public var body: some View {
        // One line: a long name is cut at its end rather than wrapping into a bar of one row.
        HStack(spacing: Metrics.gapWide) { content }
            .lineLimit(1)
            .controlSize(.small)
            .buttonStyle(BarButtonStyle())
            .padding(.horizontal, inset)
            .frame(height: TextSize.of(Metrics.contentBar))
    }
}

/// `TextButton` for SwiftUI: a button named in words in a tab's bar is the quiet grey plate, darker under the pointer.
/// Held, it dips and springs back as `PointerButtonStyle` does. `ContentBar` gives this style to every button it holds.
public struct BarButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { Plate(configuration: configuration) }

    private struct Plate: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let fill: NSColor = configuration.isPressed ? .fillSelected : hovering && enabled ? .fillHover : .fillRest
            configuration.label
                .font(.ui(TextSize.row))
                .foregroundStyle(enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .padding(.horizontal, Metrics.gap)
                .frame(height: TextSize.of(Metrics.iconButton))
                .background(
                    Color(nsColor: fill), in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
                )
                // Held, the fill darkens at once, not on the dip's spring; let go, it fades back.
                .animation(
                    configuration.isPressed || Motion.reduced ? nil : .easeOut(duration: Motion.fast),
                    value: configuration.isPressed
                )
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: hovering)
                .pressDip(configuration.isPressed)
        }
    }
}
