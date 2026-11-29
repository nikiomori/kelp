import SwiftUI

/// SwiftUI's `IconButton`: a symbol alone on a 22 pt square, sized by where it stands, with the states every
/// control has (`NSColor.controlFill`): grey under the pointer, darker and dipping when held, no plate and a tertiary
/// glyph when disabled. Its words are required, because a symbol alone says nothing to VoiceOver: they are its label
/// and its tooltip:
/// `Button { … } label: { Image(systemName: "folder") }.buttonStyle(IconButtonStyle("Reveal in Finder"))`.
public struct IconButtonStyle: ButtonStyle {
    private let label: String
    private let size: IconButton.Size
    public init(_ label: String, size: IconButton.Size = .bar) {
        self.label = label
        self.size = size
    }
    public func makeBody(configuration: Configuration) -> some View {
        Square(configuration: configuration, size: size).help(label).accessibilityLabel(label)
    }

    private struct Square: View {
        let configuration: Configuration
        let size: IconButton.Size
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let pressed = configuration.isPressed
            let fill = NSColor.controlFill(rest: nil, hovering: hovering, pressed: pressed, enabled: enabled)
            configuration.label
                .labelStyle(.iconOnly)
                .font(.symbol(size.point))
                .foregroundStyle(Color(nsColor: .controlLabel(on: false, enabled: enabled)))
                .frame(width: Metrics.control, height: Metrics.control)
                .background(
                    RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
                        .fill(Color(nsColor: fill ?? .clear))
                )
                .contentShape(Rectangle())
                // Held, the grey shows at once; let go, it fades back.
                .animation(pressed || Motion.reduced ? nil : .easeOut(duration: Motion.fast), value: pressed)
                .animation(.hover(hovering), value: hovering)
                .scaleEffect(pressed && !Motion.reduced ? Motion.pressDip(Self.square) : 1)
                .animation(Motion.reduced ? nil : .pressSpring, value: pressed)
                .onHover { hovering = $0 }
        }
        private static let square = CGSize(width: Metrics.control, height: Metrics.control)
    }
}

/// The ⋯ of a page or a row in SwiftUI: `ellipsis.circle`, named "More Actions", greying under the pointer as an icon
/// button beside it does. Its press is the menu opening, which is the system's.
public struct MoreMenu<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    public var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis.circle").font(.symbol())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().pointerMenu()
        .help(String(localized: "More Actions")).accessibilityLabel(String(localized: "More Actions"))
    }
}
