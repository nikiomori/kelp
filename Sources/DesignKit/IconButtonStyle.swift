import SwiftUI

/// SwiftUI's `IconButton`: a symbol alone on a 22 pt square, sized by where it stands, with the states every
/// control has (`NSColor.controlFill`): grey under the pointer, darker and dipping when held, no plate and a tertiary
/// glyph when disabled. Its words are required, because a symbol alone says nothing to VoiceOver: they are its label
/// and its tooltip:
/// `Button { … } label: { Image(systemName: "folder") }.buttonStyle(IconButtonStyle("Reveal in Finder"))`.
/// A toggle passes `isOn`, as `IconButton.isOn`: on, it rests on the chosen grey with its glyph in the label's colour,
/// and VoiceOver hears whether it's on.
public struct IconButtonStyle: ButtonStyle {
    private let label: String
    private let size: IconButton.Size
    private let isOn: Bool?
    public init(_ label: String, size: IconButton.Size = .bar, isOn: Bool? = nil) {
        self.label = label
        self.size = size
        self.isOn = isOn
    }
    public func makeBody(configuration: Configuration) -> some View {
        Square(configuration: configuration, size: size, on: isOn == true)
            .help(label).accessibilityLabel(label)
            .accessibilityValue(isOn.map { $0 ? String(localized: "On") : String(localized: "Off") } ?? "")
            .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }

    private struct Square: View {
        let configuration: Configuration
        let size: IconButton.Size
        let on: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let pressed = configuration.isPressed
            let rest: NSColor? = on ? .fillSelected : nil
            let fill = NSColor.controlFill(rest: rest, hovering: hovering, pressed: pressed, enabled: enabled)
            configuration.label
                .labelStyle(.iconOnly)
                .font(.symbol(size.point))
                .foregroundStyle(Color(nsColor: .controlLabel(on: on, enabled: enabled)))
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

/// The ⋯ of a page or a row in SwiftUI: `ellipsis.circle`, named "More Actions", or another button of a menu. It is the
/// icon button the AppKit bars have, and `fill` adds its items each time it opens.
public struct MoreMenu: View {
    private let symbol: String, tip: String, fill: @MainActor (NSMenu) -> Void
    public init(
        _ symbol: String = "ellipsis.circle", tip: String = String(localized: "More Actions"),
        fill: @escaping @MainActor (NSMenu) -> Void
    ) {
        (self.symbol, self.tip, self.fill) = (symbol, tip, fill)
    }
    public var body: some View { Button(symbol: symbol, tip: tip, fill: fill).fixedSize() }

    private struct Button: NSViewRepresentable {
        let symbol: String, tip: String, fill: @MainActor (NSMenu) -> Void
        func makeNSView(context: Context) -> IconButton { IconButton(.symbol(symbol), tip: tip) {} }
        func updateNSView(_ button: IconButton, context: Context) {
            button.onClick = { [weak button, fill] in
                let menu = NSMenu()
                fill(menu)
                button?.popUpMenuBelow(menu)
            }
        }
    }
}

/// A SwiftUI button that opens a menu in Kelp's card under itself: `fill` adds its items each time it opens.
public struct MenuButton<Label: View>: View {
    @State private var anchor = NSView()
    private let fill: @MainActor (NSMenu) -> Void, label: Label
    public init(fill: @escaping @MainActor (NSMenu) -> Void, @ViewBuilder label: () -> Label) {
        (self.fill, self.label) = (fill, label())
    }
    public var body: some View {
        Button {
            let menu = NSMenu()
            fill(menu)
            anchor.popUpMenuBelow(menu)
        } label: {
            label
        }
        .background(Anchor(view: anchor))
    }

    private struct Anchor: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}
